import BudgieCore
@testable import BudgieStorage
import CryptoKit
import XCTest

final class LedgerStoreTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appending(path: LedgerStore.fileName) }
    private var day = CalendarDay("2001-01-31")!
    private let appID = "fake.app"
    private let phrase = "a long fake phrase"
    private let keeper = FakeKeyKeeper()

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func open(_ other: URL? = nil) throws -> LedgerStore {
        try LedgerStore(folder: other ?? folder, appID: appID, keeper: keeper) { [unowned self] in day }
    }

    private func fake(_ seed: UInt64 = 1) throws -> Ledger { try FakeDataGenerator(seed: seed).year() }

    /// Saves a ledger and closes the file again.
    private func save(_ ledger: Ledger) throws { try open().change { $0 = ledger } }

    /// The key of the ledger in this folder.
    private func vault() throws -> Vault { try XCTUnwrap(KeyFile(in: folder)?.vault(keeper: keeper)) }

    /// Changes the saved database without the app's checks.
    private func edit(_ sql: String) throws {
        let vault = try vault(), database = try Database(contents: vault.unlock(Data(contentsOf: file)))
        try database.execute(sql)
        try vault.lock(database.contents()).write(to: file)
    }

    private func addPurchase(_ ledger: inout Ledger) throws {
        let card = ledger.accounts.values.first { $0.kind == .creditCard }!
        let category = ledger.categories.values.first { $0.kind == .spending }!
        try ledger.add(LedgerTransaction(date: day, payee: "Fake \u{0} \"'; DROP TABLE accounts; é 🐦", memo: "", account: card.id,
                                         splits: [Split(category.id, Money(cents: 123))]))
    }

    private func refused(_ expected: StorageError, line: UInt = #line, _ work: () throws -> Void) {
        XCTAssertThrowsError(try work(), line: line) { XCTAssertEqual($0 as? StorageError, expected, line: line) }
    }

    // MARK: Saving

    func testEverythingComesBackExactly() throws {
        var ledger = try fake()
        try addPurchase(&ledger)
        try ledger.setDeleted(true, ledger.activeTransactions()[5].id)
        for account in Array(ledger.accounts.keys) { try ledger.setArchived(true, account) }
        for category in ledger.categories.values where !category.isBuiltIn { try ledger.setArchived(true, category.id) }
        try save(ledger)
        XCTAssertTrue(try open().ledger == ledger)
    }

    func testChangesAreSavedOneByOne() throws {
        try save(fake())
        var expected: Ledger?
        do {
            let store = try open()
            try store.change { try self.addPurchase(&$0) }
            try store.change { try $0.setDeleted(true, $0.activeTransactions()[0].id) }
            try store.change { try $0.rename($0.accounts.keys.first!, to: "Fake Renamed") }
            expected = store.ledger
        }
        XCTAssertTrue(try open().ledger == expected)
    }

    func testEntryTimesComeBackExactly() throws {
        var ledger = try fake()
        let card = ledger.accounts.values.first { $0.kind == .creditCard }!.id
        let category = ledger.categories.values.first { $0.kind == .spending }!.id
        for seconds in [0, 978_307_200.123_456, 978_307_200.987_654, -5.5] {
            try ledger.add(LedgerTransaction(date: day, payee: "Fake Payee", account: card, splits: [Split(category, Money(cents: 5))],
                                             enteredAt: Date(timeIntervalSince1970: seconds)))
        }
        try save(ledger)
        XCTAssertTrue(try open().ledger == ledger)
        XCTAssertTrue(try open().ledger.activeTransactions() == ledger.activeTransactions())
    }

    func testNestedCategoriesAreSaved() throws {
        try save(fake())
        var saved = Ledger()
        try open().change { ledger in
            let all = ledger.categoryTree().filter { $0.category.kind != .income }.map(\.id)
            for (inner, outer) in zip(all.dropFirst(), all) { try ledger.move(inner, under: outer) }
            try ledger.setColor(.plum, all[1])
            try ledger.setColor(CategoryColor(hex: "#2E86C9"), all[3])
            try ledger.setColor(.blank, all[4])
            try ledger.setArchived(true, all[2])
            saved = ledger
        }
        XCTAssertTrue(try open().ledger == saved)
        XCTAssertGreaterThan(saved.categoryTree().map(\.depth).max() ?? 0, 3)
    }

    /// A ledger laid out as the first version of the database had it. Returns the database.
    @discardableResult
    private func saveVersion1(account: UUID = UUID(), category: UUID = UUID(), entry: UUID = UUID()) throws -> Data {
        let old = try Database()
        try Schema.prepare(old, upTo: 1)
        try old.rows("INSERT INTO accounts VALUES (?, 'Fake Card', 'creditCard', 0)", [.text(account.uuidString)])
        try old.rows("INSERT INTO categories VALUES (?, 'Fake Food', 0, 0)", [.text(category.uuidString)])
        try old.rows("INSERT INTO transactions VALUES (?, '2001-01-05', 'Fake Payee', '', ?, 0)", [
            .text(entry.uuidString),
            .text("[{\"account\":\"\(account)\",\"cents\":-5},{\"category\":\"\(category)\",\"cents\":5}]"),
        ])
        do { _ = try open() }
        let contents = try old.contents()
        try vault().lock(contents).write(to: file)
        return contents
    }

    func testUpgradingKeepsTheDataAndACopyFromBefore() throws {
        let account = UUID(), category = UUID(), entry = UUID()
        let before = try saveVersion1(account: account, category: category, entry: entry)
        let store = try open()
        XCTAssertEqual(store.ledger.balance(of: .init(account)).cents, -5)
        XCTAssertNil(store.ledger.transactions[.init(entry)]?.enteredAt)
        XCTAssertTrue(store.ledger.categories[.init(category)] == BudgetCategory(id: .init(category), name: "Fake Food"), "At the top, with no color")
        let kept = store.backups.filter { $0.reason == "Before an upgrade" && $0.day == "2001-01-31" }
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try store.vault.unlock(Data(contentsOf: kept[0].file)), before)

        let upgraded = store.ledger
        try store.change { try $0.setDeleted(true, .init(entry)) }
        for _ in 1...7 { try store.restore(kept[0]) }
        XCTAssertTrue(store.ledger == upgraded)
        XCTAssertTrue(store.backups.contains(kept[0]), "Never removed")
    }

    func testALostImportKeyIsNoticed() throws {
        let ids = BankRowID(nil)
        try save(fake())
        try open().change { ledger in
            let file = try BankFile(Data("Date,Payee,Amount\n2001-01-05,Fake Shop,-5.00".utf8)), card = ledger.accounts.values.first { $0.kind == .creditCard }!
            try ledger.add(BankImport(file, BankLayout(guessing: file, for: nil), into: card.id, of: ledger, at: .now, makeID: ids.make), key: ids.key)
        }
        XCTAssertEqual(try open().ledger.importKey, ids.key)
        try edit("DELETE FROM secrets")
        refused(.damaged) { _ = try open() }
    }

    /// Everything imported before file names were kept still opens, with its own text as the name.
    func testUpgradingImportsFromVersion4() throws {
        let account = UUID(), entry = UUID(), row = UUID()
        let old = try Database()
        try Schema.prepare(old, upTo: 4)
        try old.rows("INSERT INTO accounts (id, name, kind, isArchived) VALUES (?, 'Fake Card', 'creditCard', 0)", [.text(account.uuidString)])
        try old.rows("INSERT INTO transactions (id, date, payee, memo, lines, isDeleted) VALUES (?, '2001-01-05', 'SQ *FAKE CUP', '', ?, 0)", [
            .text(entry.uuidString),
            .text("[{\"account\":\"\(account)\",\"cents\":-5},{\"category\":\"\(BudgetCategory.uncategorized.id.uuid)\",\"cents\":5}]"),
        ])
        try old.rows("""
            INSERT INTO bankRows (id, account, entry, date, payee, cents, isPending, contents, importedAt, isUndone)
            VALUES (?, ?, ?, '2001-01-05', 'SQ *FAKE CUP', -5, 0, '["SQ *FAKE CUP"]', 0, 0)
            """, [.text(row.uuidString), .text(account.uuidString), .text(entry.uuidString)])
        try old.rows("INSERT INTO secrets VALUES ('importKey', ?)", [.text(Data(repeating: 7, count: 32).base64EncodedString())])
        do { _ = try open() }
        try vault().lock(old.contents()).write(to: file)

        let store = try open()
        XCTAssertEqual(store.ledger.bankRows[.init(row)]?.name, "SQ *FAKE CUP")
        XCTAssertNil(store.ledger.bankRows[.init(row)]?.file)
        XCTAssertEqual(store.ledger.toReview, [.init(entry)], "Nobody has looked at it")
        try store.change { try $0.apply(PayeeCleanup($0)) }
        XCTAssertEqual(store.ledger.transactions[.init(entry)]?.payee, "Fake Cup")
        XCTAssertEqual(store.ledger.bankRows[.init(row)]?.name, "Fake Cup")
    }

    func testTheBudgetStartsWithTheFirstChange() throws {
        let store = try open()
        XCTAssertNil(store.ledger.budgetStart)
        try store.change { _ in }
        XCTAssertNil(store.ledger.budgetStart, "Nothing was saved")
        try store.change { try $0.add(Account(name: "Fake Card", kind: .creditCard)) }
        XCTAssertEqual(store.ledger.budgetStart, BudgetMonth("2001-01"))
        day = CalendarDay("2001-02-05")!
        try store.change { try $0.add(BudgetCategory(name: "Fake Food")) }
        XCTAssertEqual(store.ledger.budgetStart?.text, "2001-01", "It doesn't move")
    }

    func testABudgetCanBeStartedOnItsOwn() throws {
        try saveVersion1(category: UUID())
        do {
            let store = try open()
            XCTAssertNil(store.ledger.budgetStart)
            try store.change { _ in }
            XCTAssertNil(store.ledger.budgetStart)
            try store.startBudget()
            XCTAssertEqual(store.ledger.budgetStart, BudgetMonth(day))
        }
        let started = BudgetMonth(day)
        day = CalendarDay("2001-12-05")!
        let store = try open()
        XCTAssertEqual(store.ledger.budgetStart, started, "It was saved")
        try store.startBudget()
        XCTAssertEqual(store.ledger.budgetStart, started, "It doesn't move")
    }

    func testTheStartOfTheBudgetCannotBeLost() throws {
        let store = try open(), card = Account(name: "Fake Card", kind: .creditCard)
        try store.change { try $0.add(card) }
        let before = store.ledger
        XCTAssertThrowsError(try store.change { $0 = try Ledger(accounts: [card], categories: [BudgetCategory(name: "Fake Food")], transactions: []) }) {
            XCTAssertEqual($0 as? StorageError, .cannotSave)
        }
        XCTAssertTrue(store.ledger == before)
    }

    func testUpgradingFromBeforeThereWasABudget() throws {
        let category = UUID()
        try saveVersion1(category: category)
        do {
            let store = try open(), slot = BudgetSlot(.category(.init(category)), BudgetMonth(day))
            XCTAssertNil(store.ledger.budgetStart)
            try store.change { try $0.assign(Money(cents: 700), to: slot) }
        }
        let ledger = try open().ledger
        XCTAssertEqual(ledger.budgetStart, BudgetMonth(day))
        XCTAssertEqual(ledger.assigned.values.map(\.cents), [700])
        XCTAssertEqual(ledger.budget(through: BudgetMonth(day)).last?.categories[.init(category)]?.available.cents, 695, "What was already spent that month counts")
    }

    func testBudgetChangesAreSaved() throws {
        try save(fake())
        let january = BudgetMonth("2001-01")!
        var expected: Ledger?
        do {
            let store = try open(), food = try XCTUnwrap(store.ledger.categories.values.first { $0.name == "Fake Groceries" }).id
            try store.change { try $0.assign(Money(cents: -5), to: BudgetSlot(.category(food), january)) }
            expected = store.ledger
            XCTAssertThrowsError(try store.change { $0 = try Ledger(accounts: Array($0.accounts.values), categories: $0.categories.values.filter { !$0.isBuiltIn },
                                                                    transactions: Array($0.transactions.values), budgetStart: $0.budgetStart) }, "An amount can't be dropped")
        }
        XCTAssertTrue(try open().ledger == expected)
        do {
            let store = try open()
            try store.change { $0.resetBudget(from: BudgetMonth("2001-06")!) }
            expected = store.ledger
        }
        XCTAssertTrue(try open().ledger == expected)
        XCTAssertEqual(Set(expected?.assigned.values.map(\.cents) ?? []), [0])
    }

    func testADamagedBudgetIsNoticed() throws {
        for damage in ["UPDATE assignments SET month = '2001-13'", "UPDATE assignments SET month = '2002-01'", "UPDATE assignments SET category = account",
                       "UPDATE assignments SET account = category", "UPDATE budget SET start = 'soon'", "DELETE FROM budget"] {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try save(fake())
            try edit(damage)
            refused(.damaged) { _ = try open() }
        }
    }

    func testAVersion1ExportStillRestores() throws {
        let export = try EncryptedExport.seal(saveVersion1(), passphrase: phrase, appID: appID)
        let expected = try open().ledger
        let other = folder.appending(path: "other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try open(other).restore(export: export, passphrase: phrase)
        XCTAssertTrue(try open(other).ledger == expected)
        XCTAssertEqual(expected.transactions.count, 1)
    }

    func testAFailedUpgradeChangesNothing() throws {
        try saveVersion1()
        // The column is already there, so adding it fails.
        try edit("ALTER TABLE transactions ADD COLUMN enteredAt INTEGER")
        let before = try Data(contentsOf: file)
        // The copy can't be checked either, because checking it runs the same upgrade.
        for _ in 1...3 { refused(.damaged) { _ = try open() } }
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testTheSameCopyIsKeptOnlyOnce() throws {
        try saveVersion1()
        let old = try Data(contentsOf: file)
        for _ in 1...3 {
            try old.write(to: file)
            _ = try open()
        }
        XCTAssertEqual(LedgerStore.backups(in: folder).filter { $0.reason == "Before an upgrade" }.count, 1)
    }

    func testAnUpgradeNeedsABackup() throws {
        try saveVersion1()
        let before = try Data(contentsOf: file)
        try Data().write(to: folder.appending(path: "Backups"))
        refused(.cannotBackUp) { _ = try open() }
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testARefusedChangeLeavesNothingBehind() throws {
        try save(fake())
        let store = try open(), before = store.ledger
        XCTAssertThrowsError(try store.change {
            try self.addPurchase(&$0)
            try $0.setDeleted(true, .init())
        }) { XCTAssertEqual($0 as? LedgerError, .unknownTransaction) }
        XCTAssertTrue(store.ledger == before)
        XCTAssertTrue(try Backup.ledger(in: store.contents()) == before)
    }

    func testAChangeCannotDropRecords() throws {
        let ledger = try fake()
        try save(ledger)
        do {
            let store = try open()
            for other in [Ledger(), try fake(2)] { refused(.cannotSave) { try store.change { $0 = other } } }
            XCTAssertTrue(store.ledger == ledger)
        }
        XCTAssertTrue(try open().ledger == ledger)
    }

    func testAFailedSaveLeavesNothingBehind() throws {
        try save(fake())
        let store = try open(), before = store.ledger, saved = try Data(contentsOf: file)
        // Nothing can be written here, as with a full disk.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        refused(.cannotSave) { try store.change { for _ in 1...5 { try self.addPurchase(&$0) } } }
        XCTAssertTrue(store.ledger == before)
        XCTAssertTrue(try Backup.ledger(in: store.contents()) == before)
        XCTAssertEqual(try Data(contentsOf: file), saved)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try store.change { try self.addPurchase(&$0) }
        XCTAssertEqual(store.ledger.transactions.count, before.transactions.count + 1, "Only the later change is saved")
        XCTAssertTrue(try store.vault.unlock(Data(contentsOf: file)) == store.contents())
    }

    /// As if the power went out before the new file took the old one's place.
    func testAnInterruptedSaveIsIgnored() throws {
        let ledger = try fake()
        try save(ledger)
        try Data("half a fake file".utf8).write(to: folder.appending(path: "ledger.locked.new"))
        do { XCTAssertTrue(try open().ledger == ledger) }
        try open().change { try self.addPurchase(&$0) }
        XCTAssertEqual(try open().ledger.transactions.count, ledger.transactions.count + 1)
    }

    func testNothingReadableReachesTheDisk() throws {
        try save(fake())
        let store = try open()
        try store.change { try self.addPurchase(&$0) }
        try store.restore(store.backups[0])
        let files = try snapshot()
        XCTAssertEqual(Set(files.keys), ["ledger.locked", "ledger.key", "Backups/2001-01-31.locked", "Backups/before-restore-000001-2001-01-31.locked"])
        for (name, data) in files {
            for text in ["Fake", "SQLite", "transactions"] { XCTAssertNil(data.range(of: Data(text.utf8)), "Readable text in \(name)") }
        }
    }

    func testOnlyOneCopyOfTheAppCanUseTheLedger() throws {
        let store = try open()
        refused(.inUse) { _ = try open() }
        withExtendedLifetime(store) {}
    }

    // MARK: Damage

    func testDamageIsNoticedNotGuessedAt() throws {
        try save(fake())
        let good = try Data(contentsOf: file)
        for bad in [Data(), Data("not a database, just some fake text".utf8), good.prefix(good.count / 2), good.prefix(40)] {
            try bad.write(to: file)
            refused(.damaged) { _ = try open() }
        }
        // One changed byte anywhere is noticed: the marker, the key's ID, the code's copy of the key, and the data.
        for index in [0, 16, 31, 32, 91, 92, good.count / 2, good.count - 1] {
            var changed = good
            changed[index] ^= 1
            try changed.write(to: file)
            refused(.damaged) { _ = try open() }
        }
        let changes = [
            "UPDATE transactions SET lines = replace(lines, '\"cents\":', '\"cents\":1')", "UPDATE transactions SET lines = '[]'",
            "UPDATE transactions SET date = '2001-02-30'", "UPDATE accounts SET kind = 'fake'", "DELETE FROM accounts",
            "DELETE FROM categories", "UPDATE accounts SET isArchived = 2", "UPDATE categories SET parent = id", "UPDATE categories SET parent = 'fake'",
            "UPDATE categories SET color = 'fake'", "UPDATE categories SET color = '#2e86c9'", "DROP TABLE accounts", "PRAGMA application_id = 5",
        ]
        for sql in changes {
            try good.write(to: file)
            try edit(sql)
            refused(.damaged) { _ = try open() }
        }
        try good.write(to: file)
        try edit("PRAGMA user_version = 99")
        refused(.newerVersion) { _ = try open() }
    }

    func testRecoveringFromDamageKeepsTheDamagedFile() throws {
        let ledger = try fake()
        try save(ledger)
        do { _ = try open() }
        let damaged = Data("not a database, just some fake text".utf8)
        try damaged.write(to: file)
        let store = try LedgerStore.recover(from: .backup(LedgerStore.backups(in: folder)[0]), folder: folder, appID: appID, keeper: keeper) { self.day }
        XCTAssertTrue(store.ledger == ledger)
        XCTAssertEqual(try setAside(), [damaged])
    }

    /// The contents of every file recovery kept.
    private func setAside() throws -> [Data] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("damaged-") }
            .map { try Data(contentsOf: $0) }
    }

    /// Everything in the storage folder, to prove a refusal changed nothing.
    private func snapshot() throws -> [String: Data] {
        var found: [String: Data] = [:]
        for name in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            found[name] = try? Data(contentsOf: folder.appending(path: name))
        }
        return found
    }

    func testRecoveryNeverReplacesAGoodLedger() throws {
        try save(fake())
        let export: Data
        do {
            let store = try open()
            try store.change { try self.addPurchase(&$0) }
            export = try store.export(passphrase: phrase)
            let before = try snapshot()
            for source in [LedgerStore.Source.backup(store.backups[0]), .export(export, passphrase: phrase)] {
                refused(.inUse) { _ = try LedgerStore.recover(from: source, folder: folder, appID: appID, keeper: keeper) { self.day } }
            }
            XCTAssertEqual(try snapshot(), before)
            XCTAssertNoThrow(try store.change { try self.addPurchase(&$0) }, "The open app must still be able to save")
        }
        let source = LedgerStore.Source.backup(LedgerStore.backups(in: folder)[0])
        var before = try snapshot()
        refused(.notDamaged) { _ = try LedgerStore.recover(from: source, folder: folder, appID: appID, keeper: keeper) { self.day } }
        XCTAssertEqual(try snapshot(), before)

        try edit("PRAGMA user_version = 99")
        before = try snapshot()
        refused(.newerVersion) { _ = try LedgerStore.recover(from: source, folder: folder, appID: appID, keeper: keeper) { self.day } }
        XCTAssertEqual(try snapshot(), before)
    }

    func testRecoveringFromAnExportWhenBackupsAreLostToo() throws {
        let ledger = try fake()
        try save(ledger)
        let export = try open().export(passphrase: phrase)
        try FileManager.default.removeItem(at: folder.appending(path: "Backups"))
        try Data("not a database, just some fake text".utf8).write(to: file)
        let before = try snapshot()
        refused(.wrongPassphrase) {
            _ = try LedgerStore.recover(from: .export(export, passphrase: "a wrong fake phrase"), folder: folder, appID: appID, keeper: keeper) { self.day }
        }
        XCTAssertEqual(try snapshot(), before)
        let store = try LedgerStore.recover(from: .export(export, passphrase: phrase), folder: folder, appID: appID, keeper: keeper) { self.day }
        XCTAssertTrue(store.ledger == ledger)
    }

    /// As if the app stopped after moving the damaged ledger but before the new one arrived.
    func testRecoveryCanBeRunAgainAfterStoppingPartway() throws {
        let ledger = try fake()
        try save(ledger)
        do { _ = try open() }
        try FileManager.default.moveItem(at: file, to: folder.appending(path: "damaged-fake.locked"))
        try Data("a half-made fake file".utf8).write(to: folder.appending(path: "ledger.locked.new"))
        refused(.missing) { _ = try open() }
        do { _ = try LedgerStore.recover(from: .backup(LedgerStore.backups(in: folder)[0]), folder: folder, appID: appID, keeper: keeper) { self.day } }
        XCTAssertTrue(try open().ledger == ledger)
        XCTAssertEqual(try setAside().count, 1)
    }

    func testStoppingPartwayIsNoticedEvenWithoutBackups() throws {
        let ledger = try fake()
        try save(ledger)
        let export = try open().export(passphrase: phrase)
        try FileManager.default.removeItem(at: folder.appending(path: "Backups"))
        try FileManager.default.moveItem(at: file, to: folder.appending(path: "damaged-fake.locked"))
        let before = try snapshot()
        refused(.missing) { _ = try open() }
        XCTAssertEqual(try snapshot(), before, "No empty ledger may be made")
        do { _ = try LedgerStore.recover(from: .export(export, passphrase: phrase), folder: folder, appID: appID, keeper: keeper) { self.day } }
        XCTAssertTrue(try open().ledger == ledger)
    }

    func testAnUnreadableFolderIsNotTreatedAsNew() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        refused(.cannotOpen) { _ = try open() }
    }

    func testStoppingWhileMakingTheFirstFilesIsHarmless() throws {
        for name in ["ledger.key.new", "ledger.locked.new"] { try Data("half".utf8).write(to: folder.appending(path: name)) }
        try KeyFile(Vault(), keeper: keeper).save(in: folder)
        XCTAssertTrue(try open().ledger == Ledger())
        // Once there has been a ledger, losing it is noticed, even an empty one.
        try FileManager.default.removeItem(at: file)
        refused(.missing) { _ = try open() }
    }

    func testAMissingLedgerIsNotReplacedByAnEmptyOne() throws {
        try save(fake())
        do { _ = try open() }
        try FileManager.default.removeItem(at: file)
        refused(.missing) { _ = try open() }
        XCTAssertNoThrow(try LedgerStore.recover(from: .backup(LedgerStore.backups(in: folder)[0]), folder: folder, appID: appID, keeper: keeper) { self.day })
    }

    // MARK: Backups

    func testDailyBackupHoldsTheStartOfTheDay() throws {
        let first = try fake()
        try save(first)
        let store = try open()
        XCTAssertEqual(store.backups.map(\.day), ["2001-01-31"])
        try store.change { try self.addPurchase(&$0) }
        XCTAssertTrue(try store.backups[0].ledger(store.vault) == first, "A later change must not touch today's backup")

        let second = store.ledger
        day = CalendarDay("2001-02-01")!
        try store.change { try self.addPurchase(&$0) }
        XCTAssertEqual(store.backups.map(\.day), ["2001-02-01", "2001-01-31"])
        XCTAssertTrue(try store.backups[0].ledger(store.vault) == second)
        XCTAssertNil(store.backupProblem)
    }

    func testOnlyTheLastThirtyDaysAreKept() throws {
        try save(fake())
        let store = try open()
        for n in 1...40 {
            day = CalendarDay(year: 2001, month: n <= 28 ? 2 : 3, day: n <= 28 ? n : n - 28)!
            try store.change { _ in }
        }
        XCTAssertEqual(store.backups.count, 30)
        XCTAssertEqual(store.backups.first?.day, "2001-03-12")
        XCTAssertEqual(store.backups.last?.day, "2001-02-11")
    }

    func testBackupsFromAWrongClockDoNotPushOutGoodOnes() throws {
        try save(fake())
        let store = try open()
        func backUp(_ days: ClosedRange<Int>, _ year: Int) throws {
            for n in days {
                day = CalendarDay(year: year, month: 3, day: n)!
                try store.change { _ in }
            }
        }
        try backUp(1...31, 2002)
        try backUp(1...31, 2001)
        let titles = store.backups.map(\.day)
        XCTAssertEqual(titles.filter { $0.hasPrefix("2001") }.count, 30)
        XCTAssertEqual(titles.filter { $0.hasPrefix("2002") }.count, 30, "Kept")
        XCTAssertNil(store.backupProblem)
    }

    func testADayStillGetsItsBackupAfterAWrongClock() throws {
        try save(fake())
        var early = Ledger(), late = Ledger()
        do {
            let store = try open()
            // The clock is ahead, then corrected.
            day = CalendarDay("2001-03-10")!
            try store.change { _ in }
            early = store.ledger
            day = CalendarDay("2001-03-01")!
            try store.change { try $0.add(BudgetCategory(name: "Fake Category")) }
            late = store.ledger
        }
        // The real day arrives.
        day = CalendarDay("2001-03-10")!
        let store = try open()
        let made = store.backups.filter { $0.day == "2001-03-10" }
        XCTAssertEqual(made.map(\.reason), ["Daily", "Daily, but the date may be wrong"])
        XCTAssertTrue(try made[0].ledger(store.vault) == late)
        XCTAssertTrue(try made[1].ledger(store.vault) == early, "The old one is kept")
        XCTAssertNil(store.backupProblem)
        try store.restore(made[1])
        XCTAssertTrue(store.ledger == early)
    }

    func testAWrongClockIsHandledWhileTheAppStaysOpen() throws {
        try save(fake())
        let store = try open()
        for text in ["2001-03-10", "2001-03-01", "2001-03-10"] {
            day = CalendarDay(text)!
            try store.change { _ in }
        }
        XCTAssertEqual(store.backups.filter { $0.day == "2001-03-10" }.count, 2)
    }

    func testABackupThatCannotBeRenamedIsReported() throws {
        try save(fake())
        let store = try open()
        day = CalendarDay("2001-03-10")!
        try store.change { _ in }
        day = CalendarDay("2001-03-01")!
        try store.change { _ in }
        XCTAssertNil(store.backupProblem)
        // Today's backup is already good, so only the renaming can fail.
        let backups = folder.appending(path: "Backups")
        try Data().write(to: Backup.daily(CalendarDay("2001-03-20")!, in: folder).file)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: backups.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path) }
        try store.change { _ in }
        XCTAssertEqual(store.backupProblem, .cannotBackUp)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path)
        try store.change { _ in }
        XCTAssertNil(store.backupProblem, "Cleared once it works")
    }

    func testAnUnreadableDailyBackupIsMadeAgain() throws {
        let ledger = try fake()
        try save(ledger)
        for bad in [Data(), Data("not a database, just some fake text".utf8)] {
            try bad.write(to: Backup.daily(day, in: folder).file)
            let store = try open()
            XCTAssertNil(store.backupProblem)
            XCTAssertTrue(try store.backups[0].ledger(store.vault) == ledger)
        }
    }

    func testTheFirstDataIsBackedUpAtOnce() throws {
        try open().change { try $0.add(BudgetCategory(name: "Fake Category")) }
        XCTAssertEqual(LedgerStore.backups(in: folder).count, 1)
        try FileManager.default.removeItem(at: file)
        refused(.missing) { _ = try open() }
    }

    func testBackupsKnowWhenAndWhyTheyWereMade() throws {
        let start = Date.now.addingTimeInterval(-2)
        try save(fake())
        let store = try open()
        try store.restore(store.backups[0])
        XCTAssertEqual(store.backups.map(\.reason), ["Daily", "Before a restore"])
        for backup in store.backups {
            let made = try XCTUnwrap(backup.madeAt)
            XCTAssertTrue((start...Date.now.addingTimeInterval(2)).contains(made))
        }
        XCTAssertNil(Backup.daily(CalendarDay("2001-05-05")!, in: folder).madeAt)
    }

    func testExportNamesHaveTheLedgerDateAndTime() {
        let moment = Date(timeIntervalSince1970: 978_307_200 + 3_723), zone = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(EncryptedExport.fileName(ledger: "Fake Ledger", at: moment, in: zone), "Fake Ledger-2001-01-01-010203.budgie")
        XCTAssertEqual(EncryptedExport.fileName(ledger: "Fake/One:Two", at: moment, in: TimeZone(secondsFromGMT: -7200)!),
                       "Fake-One-Two-2000-12-31-230203.budgie")
    }

    func testARestoreNeedsAReadableBackupsFolder() throws {
        try save(fake())
        let store = try open()
        let daily = store.backups[0]
        try store.change { try $0.add(BudgetCategory(name: "Fake Category")) }
        try store.restore(daily)
        let copy = try XCTUnwrap(store.backups.first { $0.reason == "Before a restore" })
        let contents = try Data(contentsOf: copy.file), current = store.ledger

        // Files can still be written here, but not listed.
        let backups = folder.appending(path: "Backups")
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: backups.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path) }
        refused(.cannotBackUp) { try store.restore(daily) }
        XCTAssertTrue(store.ledger == current)
        XCTAssertEqual(try Data(contentsOf: copy.file), contents, "The first copy is untouched")
        try store.change { _ in }
        XCTAssertEqual(store.backupProblem, .cannotBackUp)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path)
        try store.restore(daily)
        XCTAssertEqual(store.backups.filter { $0.reason == "Before a restore" }.count, 2)
    }

    func testOnlyADailyBackupMayReplaceAFile() throws {
        let ledger = try fake()
        try save(ledger)
        let store = try open(), contents = try store.contents()
        let copy = try Backup.beforeRestore(day, in: folder)
        try copy.write(contents, holding: ledger, store.vault)
        refused(.cannotBackUp) { try copy.write(contents, holding: ledger, store.vault) }
        try Backup.daily(day, in: folder).write(contents, holding: ledger, store.vault)
    }

    func testFilesArePrivate() throws {
        try save(fake())
        for url in [file, folder.appending(path: KeyFile.name), Backup.daily(day, in: folder).file] {
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        }
    }

    func testPrintingASourceHidesThePassphrase() {
        let source = LedgerStore.Source.export(Data(), passphrase: phrase)
        var dumped = ""
        dump(source, to: &dumped)
        for text in ["\(source)", String(reflecting: source), dumped] { XCTAssertFalse(text.contains("phrase\"") || text.contains(phrase)) }
    }

    func testRestoringABackupIsExactAndCanBeUndone() throws {
        let first = try fake()
        try save(first)
        let store = try open()
        try store.change { try self.addPurchase(&$0) }
        let second = store.ledger
        try store.restore(store.backups[0])
        XCTAssertTrue(store.ledger == first)
        try store.restore(store.backups.first { !$0.isDaily }!)
        XCTAssertTrue(store.ledger == second)
        for _ in 1...8 { try store.restore(store.backups[0]) }
        XCTAssertEqual(store.backups.filter { !$0.isDaily }.count, 5)
    }

    func testAFailedBackupIsReported() throws {
        try save(fake())
        try FileManager.default.removeItem(at: folder.appending(path: "Backups"))
        try Data().write(to: folder.appending(path: "Backups"))
        let store = try open()
        XCTAssertEqual(store.backupProblem, .cannotBackUp)
        let before = store.ledger
        refused(.cannotBackUp) { try store.restore(export: store.export(passphrase: phrase), passphrase: phrase) }
        XCTAssertTrue(store.ledger == before, "Nothing may be replaced without a backup")
    }

    func testDamagedBackupChangesNothing() throws {
        try save(fake())
        let store = try open(), before = store.ledger
        try Data("not a database, just some fake text".utf8).write(to: store.backups[0].file)
        refused(.damaged) { try store.restore(store.backups[0]) }
        XCTAssertTrue(store.ledger == before)
    }

    // MARK: Keys and the recovery code

    private func keepCode() throws -> RecoveryCode {
        let code = RecoveryCode(), store = try open()
        XCTAssertFalse(store.hasRecoveryCode)
        XCTAssertTrue(try store.use(code))
        XCTAssertTrue(store.hasRecoveryCode)
        return code
    }

    func testTheCodeOpensTheLedgerOnAnotherMac() throws {
        let ledger = try fake(), other = FakeKeyKeeper()
        try save(ledger)
        let code = try keepCode()
        func openThere() throws -> LedgerStore { try LedgerStore(folder: folder, appID: appID, keeper: other) { self.day } }
        let before = try snapshot()
        refused(.needsRecoveryCode) { _ = try openThere() }
        refused(.wrongRecoveryCode) { try LedgerStore.unlock(folder: folder, code: RecoveryCode(), keeper: other) }
        XCTAssertEqual(try snapshot(), before, "No empty ledger may be made")

        try LedgerStore.unlock(folder: folder, code: XCTUnwrap(RecoveryCode(typed: code.text.lowercased())), keeper: other)
        let store = try openThere()
        XCTAssertTrue(store.ledger == ledger)
        XCTAssertTrue(store.hasRecoveryCode)
        XCTAssertNil(store.backupProblem)
        XCTAssertTrue(try store.backups[0].ledger(store.vault) == ledger)
    }

    /// Each file carries its own copy of the key, so the code works with whichever is left.
    func testTheCodeWorksWithAnyOneFileLeft() throws {
        let ledger = try fake()
        try save(ledger)
        let code = try keepCode()
        // Made after the code was kept.
        day = CalendarDay("2001-02-01")!
        do { _ = try open() }
        try FileManager.default.removeItem(at: folder.appending(path: KeyFile.name))
        refused(.needsRecoveryCode) { _ = try open() }
        try FileManager.default.removeItem(at: file)
        try FileManager.default.removeItem(at: Backup.daily(CalendarDay("2001-01-31")!, in: folder).file)
        refused(.needsRecoveryCode) { _ = try open() }
        try LedgerStore.unlock(folder: folder, code: code, keeper: keeper)
        refused(.missing) { _ = try open() }
        let store = try LedgerStore.recover(from: .backup(LedgerStore.backups(in: folder)[0]), folder: folder, appID: appID, keeper: keeper) { self.day }
        XCTAssertTrue(store.ledger == ledger)
    }

    func testANewCodeReplacesTheOldOneForTheLedger() throws {
        try save(fake())
        let old = try keepCode(), new = RecoveryCode()
        do { XCTAssertTrue(try open().use(new)) }
        XCTAssertTrue(try open().ledger == fake())
        // Without the earlier backup and key file, only the ledger can answer.
        try FileManager.default.removeItem(at: folder.appending(path: "Backups"))
        try FileManager.default.removeItem(at: folder.appending(path: KeyFile.name))
        refused(.wrongRecoveryCode) { try LedgerStore.unlock(folder: folder, code: old, keeper: keeper) }
        XCTAssertNoThrow(try LedgerStore.unlock(folder: folder, code: new, keeper: keeper))
    }

    func testTheFirstCodeOpensBackupsMadeBeforeIt() throws {
        let ledger = try fake()
        try save(ledger)
        let made = Date(timeIntervalSince1970: 978_307_200), daily = Backup.daily(day, in: folder)
        try FileManager.default.setAttributes([.modificationDate: made], ofItemAtPath: daily.file.path)
        let code = try keepCode()
        XCTAssertEqual(daily.madeAt, made, "The list still shows when it was made")
        for name in ["ledger.locked", "ledger.key"] { try FileManager.default.removeItem(at: folder.appending(path: name)) }
        try LedgerStore.unlock(folder: folder, code: code, keeper: keeper)
        XCTAssertTrue(try daily.ledger(vault()) == ledger)
    }

    func testABackupThatCannotGetTheFirstCodeIsReportedAndKept() throws {
        try save(fake())
        let store = try open(), backups = folder.appending(path: "Backups"), before = try Data(contentsOf: store.backups[0].file)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: backups.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path) }
        XCTAssertFalse(try store.use(RecoveryCode()))
        XCTAssertTrue(store.hasRecoveryCode)
        XCTAssertEqual(try Data(contentsOf: store.backups[0].file), before)
    }

    /// An old code can still open an old backup, but using it must not stop the newer code from working.
    func testUnlockingWithAnOldCodeKeepsTheNewOne() throws {
        for losesKeyFile in [true, false] {
            try tearDownWithError()
            try setUpWithError()
            try save(fake())
            let old = try keepCode(), new = RecoveryCode(), other = FakeKeyKeeper()
            do { XCTAssertTrue(try open().use(new)) }
            if losesKeyFile { try FileManager.default.removeItem(at: folder.appending(path: KeyFile.name)) }
            try LedgerStore.unlock(folder: folder, code: old, keeper: other)
            do { try LedgerStore(folder: folder, appID: appID, keeper: other) { self.day }.change { try self.addPurchase(&$0) } }
            XCTAssertNotNil(KeyFile(in: folder)?.vault(code: new))
            let header = try XCTUnwrap(Vault.header(at: file))
            XCTAssertNotNil(Vault(id: header.id, recovery: header.recovery, code: new))
            XCTAssertNil(Vault(id: header.id, recovery: header.recovery, code: old))
        }
    }

    func testACodeThatCannotBeSavedChangesNothing() throws {
        try save(fake())
        let old = try keepCode(), store = try open(), before = try snapshot()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        refused(.cannotSave) { _ = try store.use(RecoveryCode()) }
        XCTAssertEqual(try snapshot(), before)
        XCTAssertNotNil(KeyFile(in: folder)?.vault(code: old))
    }

    func testAnExportStartsAgainWhenTheKeyIsLost() throws {
        let ledger = try fake(), other = FakeKeyKeeper()
        try save(ledger)
        let code = try keepCode(), export = try open().export(passphrase: phrase), before = try snapshot()
        refused(.needsRecoveryCode) {
            _ = try LedgerStore.recover(from: .backup(LedgerStore.backups(in: folder)[0]), folder: folder, appID: appID, keeper: other) { self.day }
        }
        XCTAssertEqual(try snapshot(), before)
        do {
            let store = try LedgerStore.recover(from: .export(export, passphrase: phrase), folder: folder, appID: appID, keeper: other) { self.day }
            XCTAssertTrue(store.ledger == ledger)
            XCTAssertFalse(store.hasRecoveryCode, "The new key needs its own code")
            XCTAssertNil(store.backupProblem)
        }
        XCTAssertTrue(try LedgerStore(folder: folder, appID: appID, keeper: other) { self.day }.ledger == ledger)
        // The old files were kept together, and their code still opens them.
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("damaged-") }
        XCTAssertEqual(names.count, 1)
        let kept = folder.appending(path: try XCTUnwrap(names.first))
        for (name, data) in before { XCTAssertEqual(try Data(contentsOf: kept.appending(path: name)), data) }
        try LedgerStore.unlock(folder: kept, code: code, keeper: other)
        XCTAssertTrue(try LedgerStore(folder: kept, appID: appID, keeper: other) { self.day }.ledger == ledger)
    }

    func testABackupWithAnotherKeyIsNeverReplaced() throws {
        try save(fake())
        let foreign = try Vault().lock(Data("Fake".utf8)), today = Backup.daily(day, in: folder)
        try foreign.write(to: today.file)
        let store = try open()
        XCTAssertEqual(store.backupProblem, .cannotBackUp)
        XCTAssertEqual(try Data(contentsOf: today.file), foreign)
        refused(.lockedElsewhere) { try store.restore(today) }
    }

    func testAChipThatCannotBeUsedSavesNothing() throws {
        struct Broken: KeyKeeper {
            func lock(_ key: SymmetricKey, for id: Data) throws -> Data { Data() }
            func unlock(_ locked: Data, for id: Data) throws -> SymmetricKey { throw StorageError.noChip }
        }
        refused(.noChip) { _ = try LedgerStore(folder: folder, appID: appID, keeper: Broken()) }
        XCTAssertTrue(try snapshot().isEmpty)
    }

    func testTypedCodes() throws {
        let code = RecoveryCode()
        XCTAssertEqual(code.text.count, 29)
        for typed in [code.text, code.text.lowercased(), code.text.replacingOccurrences(of: "-", with: " ") + "\n",
                      code.text.replacingOccurrences(of: "0", with: "o").replacingOccurrences(of: "1", with: "l")] {
            XCTAssertEqual(RecoveryCode(typed: typed), code)
        }
        for bad in ["", String(code.text.dropLast()), code.text + "A", "U" + code.text.dropFirst(), "é" + code.text.dropFirst()] { XCTAssertNil(RecoveryCode(typed: bad)) }
        XCTAssertNotEqual(code, RecoveryCode())
        XCTAssertFalse("\(code)".contains(code.text.prefix(4)))
    }

    // MARK: Encrypted export

    func testExportRestoresExactlyIntoAnEmptyApp() throws {
        let ledger = try fake()
        try save(ledger)
        let export = try open().export(passphrase: phrase)
        for text in ["Fake", "SQLite", "transactions"] { XCTAssertNil(export.range(of: Data(text.utf8)), "Readable text in the export") }

        let other = folder.appending(path: "other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try open(other).restore(export: export, passphrase: phrase)
        XCTAssertTrue(try open(other).ledger == ledger)
    }

    func testExportRefusals() throws {
        try save(fake())
        let store = try open(), before = store.ledger
        let export = try store.export(passphrase: phrase)
        XCTAssertNotEqual(export, try store.export(passphrase: phrase), "Each export has its own salt")
        refused(.passphraseTooShort) { _ = try store.export(passphrase: "short") }
        refused(.wrongPassphrase) { try store.restore(export: export, passphrase: phrase + "!") }
        refused(.wrongPassphrase) { try store.restore(export: export.dropLast(), passphrase: phrase) }
        refused(.notAnExport) { try store.restore(export: Data("fake".utf8), passphrase: phrase) }
        refused(.notAnExport) { try store.restore(export: export.prefix(40), passphrase: phrase) }
        refused(.wrongApp) { _ = try EncryptedExport.open(export, passphrase: phrase, appID: "fake.other") }
        // One changed byte anywhere is noticed: the marker, rounds, salt, app ID and data.
        for index in [0, 16, 19, 20, 36, 37, 50, export.count / 2, export.count - 1] {
            var changed = export
            changed[index] ^= 1
            XCTAssertThrowsError(try store.restore(export: changed, passphrase: phrase), "Byte \(index)")
        }
        XCTAssertTrue(store.ledger == before)
        XCTAssertEqual(store.backups.filter { !$0.isDaily }.count, 0)
    }

    func testAccentsTypedDifferentlyStillOpen() throws {
        let sealed = try EncryptedExport.seal(Data("Fake".utf8), passphrase: "caf\u{E9} fake phrase", appID: appID)
        XCTAssertEqual(try EncryptedExport.open(sealed, passphrase: "cafe\u{301} fake phrase", appID: appID), Data("Fake".utf8))
    }

    func testErrorsHaveMessages() { for error in StorageError.allCases { XCTAssertFalse(error.message.isEmpty) } }

    func testTodayFollowsTheTimeZone() {
        let moment = Date(timeIntervalSince1970: 978_307_200)
        XCTAssertEqual(CalendarDay.today(moment, in: TimeZone(secondsFromGMT: 0)!).text, "2001-01-01")
        XCTAssertEqual(CalendarDay.today(moment, in: TimeZone(secondsFromGMT: -3600)!).text, "2000-12-31")
    }
}
