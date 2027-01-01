import BudgieCore
import Foundation

/// How a ledger is laid out in the database, following the sync rules in docs/spec.md:
/// every record has one globally unique ID, nothing else must be unique, and balances aren't stored.
enum Schema {
    /// Marks the file as Budgie's.
    private static let applicationID = 0x42444745

    /// Each entry moves the database up one version. Only ever add to the end, and only add tables or
    /// columns. Never change, rename or remove what is here.
    private static let versions = [
        """
        CREATE TABLE accounts (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            kind TEXT NOT NULL,
            isArchived INTEGER NOT NULL
        ) STRICT;
        CREATE TABLE categories (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            isIncome INTEGER NOT NULL,
            isArchived INTEGER NOT NULL
        ) STRICT;
        CREATE TABLE transactions (
            id TEXT PRIMARY KEY NOT NULL,
            date TEXT NOT NULL,
            payee TEXT NOT NULL,
            memo TEXT NOT NULL,
            lines TEXT NOT NULL,
            isDeleted INTEGER NOT NULL
        ) STRICT;
        """,
        // Milliseconds since 1970.
        "ALTER TABLE transactions ADD COLUMN enteredAt INTEGER",
        """
        ALTER TABLE categories ADD COLUMN parent TEXT;
        ALTER TABLE categories ADD COLUMN position INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE categories ADD COLUMN color TEXT;
        """,
        // The row's `contents` is everything the bank said. A layout's ID is its account's.
        """
        CREATE TABLE bankRows (
            id TEXT PRIMARY KEY NOT NULL,
            account TEXT NOT NULL,
            entry TEXT NOT NULL,
            date TEXT NOT NULL,
            payee TEXT NOT NULL,
            cents INTEGER NOT NULL,
            isPending INTEGER NOT NULL,
            contents TEXT NOT NULL,
            importedAt INTEGER NOT NULL,
            isUndone INTEGER NOT NULL
        ) STRICT;
        CREATE TABLE bankLayouts (
            id TEXT PRIMARY KEY NOT NULL,
            layout TEXT NOT NULL
        ) STRICT;
        CREATE TABLE secrets (
            id TEXT PRIMARY KEY NOT NULL,
            value TEXT NOT NULL
        ) STRICT;
        """,
        // `name` is what the import called the payee. Rows from before this kept the bank's own text.
        """
        CREATE TABLE importedFiles (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            headings TEXT NOT NULL
        ) STRICT;
        ALTER TABLE bankRows ADD COLUMN file TEXT;
        ALTER TABLE bankRows ADD COLUMN name TEXT;
        """,
        // An assignment's ID is made from its category or card and its month, so two devices that fill in the same one
        // share a record. It names a category or an account, never both. `start` is the first day of the budget's first month.
        """
        CREATE TABLE assignments (
            id TEXT PRIMARY KEY NOT NULL,
            category TEXT,
            account TEXT,
            month TEXT NOT NULL,
            cents INTEGER NOT NULL
        ) STRICT;
        CREATE TABLE budget (
            id TEXT PRIMARY KEY NOT NULL,
            start TEXT NOT NULL
        ) STRICT;
        """,
        // Everything imported before this counts as not reviewed. `joinedFrom` is the transaction a row goes back to if it is separated.
        """
        ALTER TABLE bankRows ADD COLUMN isReviewed INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE bankRows ADD COLUMN joinedFrom TEXT;
        ALTER TABLE bankRows ADD COLUMN joinedAs TEXT;
        """,
    ]

    private static let tables = ["accounts", "categories", "transactions", "bankRows", "importedFiles", "bankLayouts", "secrets", "assignments", "budget"]
    /// The secret's name in the database.
    private static let importKey = "importKey"
    /// The ID of the only row in the budget table.
    private static let budgetID = "budget"

    /// Checks the file is sound and one of ours, then brings it up to date. Tests can stop at an older version.
    static func prepare(_ database: Database, upTo target: Int? = nil) throws(StorageError) {
        let version = try check(database), target = target ?? versions.count
        guard version < target else { return }
        try database.atomically { () throws(StorageError) in
            for sql in versions[version..<target] { try database.execute(sql) }
            try database.execute("PRAGMA application_id = \(applicationID)")
            try database.execute("PRAGMA user_version = \(target)")
        }
    }

    /// Whether this holds data that `prepare` would change.
    static func needsUpgrade(_ database: Database) throws(StorageError) -> Bool {
        (1..<versions.count).contains(try check(database))
    }

    /// Returns the version.
    private static func check(_ database: Database) throws(StorageError) -> Int {
        guard try database.rows("PRAGMA integrity_check") == [[.text("ok")]] else { throw .damaged }
        let version = try number(database, "PRAGMA user_version")
        let tables = try number(database, "SELECT count(*) FROM sqlite_schema")
        let owner = try number(database, "PRAGMA application_id")
        guard owner == applicationID || (owner == 0 && version == 0 && tables == 0) else { throw .damaged }
        guard version <= versions.count else { throw .newerVersion }
        guard version >= 0 else { throw .damaged }
        return version
    }

    private static func number(_ database: Database, _ sql: String) throws(StorageError) -> Int {
        guard let value = try database.rows(sql).first?.first?.integer else { throw .damaged }
        return value
    }

    // MARK: Saving

    /// Writes only the records that differ. The ledger never removes one, so there is nothing to delete.
    static func save(_ new: Ledger, over old: Ledger, in database: Database) throws(StorageError) {
        for account in new.accounts.values where old.accounts[account.id] != account {
            try database.rows("INSERT OR REPLACE INTO accounts (id, name, kind, isArchived) VALUES (?, ?, ?, ?)", [
                .text(account.id.uuid.uuidString), .text(account.name), .text(account.kind.rawValue), .flag(account.isArchived),
            ])
        }
        for category in new.categories.values where !category.isBuiltIn && old.categories[category.id] != category {
            try database.rows("""
                INSERT OR REPLACE INTO categories (id, name, isIncome, isArchived, parent, position, color) VALUES (?, ?, ?, ?, ?, ?, ?)
                """, [
                .text(category.id.uuid.uuidString), .text(category.name), .flag(category.kind == .income), .flag(category.isArchived),
                category.parent.map { .text($0.uuid.uuidString) } ?? .null, .integer(category.position), category.color.map { .text($0.rawValue) } ?? .null,
            ])
        }
        for entry in new.transactions.values where old.transactions[entry.id] != entry {
            try database.rows("""
                INSERT OR REPLACE INTO transactions (id, date, payee, memo, lines, isDeleted, enteredAt) VALUES (?, ?, ?, ?, ?, ?, ?)
                """, [
                .text(entry.id.uuid.uuidString), .text(entry.date.text), .text(entry.payee), .text(entry.memo),
                .text(try encode(entry.lines)), .flag(entry.isDeleted), try milliseconds(entry.enteredAt),
            ])
        }
        for file in new.importedFiles.values where old.importedFiles[file.id] != file {
            try database.rows("INSERT OR REPLACE INTO importedFiles (id, name, headings) VALUES (?, ?, ?)", [
                .text(file.id.uuid.uuidString), .text(file.name), .text(try json(file.headings)),
            ])
        }
        for row in new.bankRows.values where old.bankRows[row.id] != row {
            try database.rows("""
                INSERT OR REPLACE INTO bankRows (id, account, entry, date, payee, cents, isPending, contents, importedAt, isUndone, file, name, isReviewed, joinedFrom, joinedAs)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [
                .text(row.id.uuid.uuidString), .text(row.account.uuid.uuidString), .text(row.transaction.uuid.uuidString), .text(row.date.text),
                .text(row.payee), .integer(row.amount.cents), .flag(row.isPending), .text(try json(row.cells)), try milliseconds(row.importedAt),
                .flag(row.isUndone), row.file.map { .text($0.uuid.uuidString) } ?? .null, .text(row.name),
                .flag(row.isReviewed), row.joined.map { .text($0.from.uuid.uuidString) } ?? .null, row.joined.map { .text($0.kind.rawValue) } ?? .null,
            ])
        }
        for (account, layout) in new.bankLayouts where old.bankLayouts[account] != layout {
            try database.rows("INSERT OR REPLACE INTO bankLayouts (id, layout) VALUES (?, ?)", [.text(account.uuid.uuidString), .text(try json(layout))])
        }
        if let key = new.importKey, key != old.importKey {
            try database.rows("INSERT OR REPLACE INTO secrets (id, value) VALUES (?, ?)", [.text(importKey), .text(key.base64EncodedString())])
        }
        for (slot, amount) in new.assigned where old.assigned[slot] != amount {
            let (category, account) = ids(slot.target)
            try database.rows("INSERT OR REPLACE INTO assignments (id, category, account, month, cents) VALUES (?, ?, ?, ?, ?)", [
                .text(id(of: slot)), category.map { .text($0.uuidString) } ?? .null, account.map { .text($0.uuidString) } ?? .null,
                .text(slot.month.text), .integer(amount.cents),
            ])
        }
        if let start = new.budgetStart, start != old.budgetStart {
            try database.rows("INSERT OR REPLACE INTO budget (id, start) VALUES (?, ?)", [.text(budgetID), .text(start.firstDay.text)])
        }
    }

    private static func ids(_ target: BudgetSlot.Target) -> (category: UUID?, account: UUID?) {
        switch target {
        case .category(let id): (id.uuid, nil)
        case .card(let id): (nil, id.uuid)
        }
    }

    private static func id(of slot: BudgetSlot) -> String {
        let (category, account) = ids(slot.target)
        return "\((category ?? account)!.uuidString) \(slot.month.text)"
    }

    static func replaceEverything(with new: Ledger, in database: Database) throws(StorageError) {
        for table in tables { try database.execute("DELETE FROM \(table)") }
        try save(new, over: Ledger(), in: database)
    }

    // MARK: Loading

    /// Anything unexpected means the data is damaged. It is never skipped or guessed at.
    static func load(_ database: Database) throws(StorageError) -> Ledger {
        var accounts: [Account] = []
        for row in try database.rows("SELECT id, name, kind, isArchived FROM accounts") {
            guard let id = row[0].uuid, let name = row[1].text, let kind = row[2].text.flatMap(Account.Kind.init),
                  let isArchived = row[3].flag else { throw .damaged }
            accounts.append(Account(id: .init(id), name: name, kind: kind, isArchived: isArchived))
        }
        var categories: [BudgetCategory] = []
        for row in try database.rows("SELECT id, name, isIncome, isArchived, parent, position, color FROM categories") {
            guard let id = row[0].uuid, let name = row[1].text, let isIncome = row[2].flag,
                  let isArchived = row[3].flag, let position = row[5].integer else { throw .damaged }
            let parent = row[4].uuid, color = row[6].text.flatMap(CategoryColor.init(rawValue:))
            guard parent != nil || row[4] == .null, color != nil || row[6] == .null else { throw .damaged }
            categories.append(BudgetCategory(id: .init(id), name: name, isIncome: isIncome, isArchived: isArchived,
                                             parent: parent.map { .init($0) }, position: position, color: color))
        }
        var transactions: [LedgerTransaction] = []
        for row in try database.rows("SELECT id, date, payee, memo, lines, isDeleted, enteredAt FROM transactions") {
            guard let id = row[0].uuid, let date = row[1].text.flatMap({ CalendarDay($0) }), let payee = row[2].text,
                  let memo = row[3].text, let lines = row[4].text, let isDeleted = row[5].flag else { throw .damaged }
            let enteredAt = row[6].integer.map { Date(timeIntervalSince1970: Double($0) / 1000) }
            guard enteredAt != nil || row[6] == .null else { throw .damaged }
            do {
                transactions.append(try LedgerTransaction(id: .init(id), date: date, payee: payee, memo: memo,
                                                          lines: decode(lines), enteredAt: enteredAt, isDeleted: isDeleted))
            } catch { throw .damaged }
        }
        var files: [ImportedFile] = []
        for row in try database.rows("SELECT id, name, headings FROM importedFiles") {
            guard let id = row[0].uuid, let name = row[1].text, let headings = row[2].text else { throw .damaged }
            files.append(ImportedFile(id: .init(id), name: name, headings: try read([String].self, headings)))
        }
        var bankRows: [BankRow] = []
        for row in try database.rows("""
            SELECT id, account, entry, date, payee, cents, isPending, contents, importedAt, isUndone, file, name, isReviewed, joinedFrom, joinedAs FROM bankRows
            """) {
            guard let id = row[0].uuid, let account = row[1].uuid, let entry = row[2].uuid, let date = row[3].text.flatMap({ CalendarDay($0) }),
                  let payee = row[4].text, let cents = row[5].integer, let isPending = row[6].flag, let contents = row[7].text,
                  let importedAt = row[8].integer, let isUndone = row[9].flag, let isReviewed = row[12].flag else { throw .damaged }
            let file = row[10].uuid, name = row[11].text
            guard file != nil || row[10] == .null, name != nil || row[11] == .null else { throw .damaged }
            var joined: BankRow.Joined?
            if row[13] != .null || row[14] != .null {
                guard let from = row[13].uuid, let kind = row[14].text.flatMap(Match.Kind.init) else { throw .damaged }
                joined = .init(from: .init(from), kind: kind)
            }
            bankRows.append(BankRow(id: .init(id), account: .init(account), transaction: .init(entry), date: date, payee: payee,
                                    amount: Money(cents: cents), isPending: isPending, cells: try read([String].self, contents),
                                    name: name, file: file.map { .init($0) }, importedAt: Date(timeIntervalSince1970: Double(importedAt) / 1000), isUndone: isUndone,
                                    isReviewed: isReviewed, joined: joined))
        }
        var layouts: [RecordID<Account>: BankLayout] = [:]
        for row in try database.rows("SELECT id, layout FROM bankLayouts") {
            guard let id = row[0].uuid, let layout = row[1].text else { throw .damaged }
            layouts[.init(id)] = try read(BankLayout.self, layout)
        }
        var key: Data?
        if let row = try database.rows("SELECT value FROM secrets WHERE id = ?", [.text(importKey)]).first {
            key = row[0].text.flatMap { Data(base64Encoded: $0) }
            guard key?.count == 32 else { throw .damaged }
        }
        // Without it, the next import would add every row again.
        guard key != nil || bankRows.isEmpty else { throw .damaged }
        var assigned: [BudgetSlot: Money] = [:]
        for row in try database.rows("SELECT id, category, account, month, cents FROM assignments") {
            guard let month = row[3].text.flatMap({ BudgetMonth($0) }), let cents = row[4].integer else { throw .damaged }
            let target: BudgetSlot.Target
            switch (row[1].uuid, row[2].uuid) {
            case (let category?, nil) where row[2] == .null: target = .category(.init(category))
            case (nil, let account?) where row[1] == .null: target = .card(.init(account))
            default: throw .damaged
            }
            let slot = BudgetSlot(target, month)
            guard row[0].text == id(of: slot) else { throw .damaged }
            assigned[slot] = Money(cents: cents)
        }
        var start: BudgetMonth?
        if let row = try database.rows("SELECT start FROM budget WHERE id = ?", [.text(budgetID)]).first {
            start = row[0].text.flatMap { CalendarDay($0) }.map { BudgetMonth($0) }
            guard start != nil else { throw .damaged }
        }
        do {
            return try Ledger(accounts: accounts, categories: categories, transactions: transactions, bankRows: bankRows,
                              importedFiles: files, bankLayouts: layouts, importKey: key,
                              budgetStart: start, assigned: assigned)
        } catch { throw .damaged }
    }

    private static func milliseconds(_ date: Date?) throws(StorageError) -> Database.Value {
        guard let date else { return .null }
        guard let whole = Int(exactly: (date.timeIntervalSince1970 * 1000).rounded()) else { throw .cannotSave }
        return .integer(whole)
    }

    private static func json(_ value: some Encodable) throws(StorageError) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(value) else { throw .cannotSave }
        return String(decoding: data, as: UTF8.self)
    }

    private static func read<Value: Decodable>(_ type: Value.Type, _ text: String) throws(StorageError) -> Value {
        guard let value = try? JSONDecoder().decode(type, from: Data(text.utf8)) else { throw .damaged }
        return value
    }

    // MARK: Lines. All of a transaction's lines are one field, so a sync can never mix two versions of a split.

    private struct SavedLine: Codable {
        var account: UUID?
        var category: UUID?
        var cents: Int
    }

    private static func encode(_ lines: [Line]) throws(StorageError) -> String {
        try json(lines.map { SavedLine(account: $0.account?.uuid, category: $0.category?.uuid, cents: $0.amount.cents) })
    }

    private static func decode(_ text: String) throws(StorageError) -> [Line] {
        var lines: [Line] = []
        for line in try read([SavedLine].self, text) {
            let amount = Money(cents: line.cents)
            switch (line.account, line.category) {
            case (let account?, let category?): lines.append(.both(.init(account), .init(category), amount))
            case (let account?, nil): lines.append(.account(.init(account), amount))
            case (nil, let category?): lines.append(.category(.init(category), amount))
            case (nil, nil): throw .damaged
            }
        }
        return lines
    }
}

extension Database.Value {
    fileprivate static func flag(_ value: Bool) -> Self { .integer(value ? 1 : 0) }
    fileprivate var flag: Bool? { [0: false, 1: true][integer ?? -1] }
    fileprivate var uuid: UUID? { text.flatMap(UUID.init(uuidString:)) }
}
