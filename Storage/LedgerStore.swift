import BudgieCore
import Foundation

/// The saved ledger. Every change is on disk before anyone sees it, or it didn't happen.
///
/// The database is only ever readable in memory. Each save locks the whole of it and replaces the file.
public final class LedgerStore {
    static let fileExtension = "locked"
    static let fileName = "ledger.\(fileExtension)"

    public private(set) var ledger: Ledger
    /// Set when the last daily backup failed. The app must show it, but can keep working.
    public private(set) var backupProblem: StorageError?

    /// The day whose backup is known to be good, so it is read only once.
    private var backedUp: CalendarDay?

    private let folder: URL
    private let appID: String
    private let today: () -> CalendarDay
    private let lock: FolderLock
    private var keyFile: KeyFile
    private(set) var vault: Vault
    /// Nil after a save that didn't reach the disk, so it is made again from the ledger.
    private var open: Database?

    private var file: URL { folder.appending(path: Self.fileName) }

    /// Opens the ledger in this folder, or starts an empty one if the app has never saved anything.
    public convenience init(folder: URL, appID: String, keeper: any KeyKeeper = SecurityChip(),
                            today: @escaping () -> CalendarDay = { .today() }) throws(StorageError) {
        try self.init(folder: folder, appID: appID, keeper: keeper, today: today, lock: FolderLock(folder))
    }

    private init(folder: URL, appID: String, keeper: any KeyKeeper, today: @escaping () -> CalendarDay, lock: FolderLock) throws(StorageError) {
        let file = folder.appending(path: Self.fileName)
        var keyFile: KeyFile, vault: Vault
        let database: Database
        if try Self.isUnused(folder) {
            vault = try Vault()
            keyFile = try KeyFile(vault, keeper: keeper)
            try keyFile.save(in: folder)
            database = try Database()
            try Schema.prepare(database)
            try SafeFile.write(vault.lock(database.contents()), to: file)
        } else {
            (keyFile, vault) = try Self.unlock(folder, keeper)
            guard FileManager.default.fileExists(atPath: file.path) else { throw .missing }
            guard let locked = try? Data(contentsOf: file) else { throw .cannotOpen }
            let contents: Data
            do { contents = try vault.unlock(locked) } catch { throw .damaged }
            database = try Database(contents: contents)
            if try Schema.needsUpgrade(database) {
                // No backup, no upgrade.
                if !Backup.isKept(contents, in: folder, vault) {
                    try Backup.beforeUpgrade(today(), in: folder).write(contents, holding: Backup.ledger(in: contents), vault)
                }
                try Schema.prepare(database)
                // Must be readable before it replaces the old one.
                _ = try Schema.load(database)
                try SafeFile.write(vault.lock(database.contents()), to: file)
            }
        }
        ledger = try Schema.load(database)
        if !keyFile.hasLedger {
            keyFile.hasLedger = true
            try keyFile.save(in: folder)
        }
        open = database
        self.folder = folder
        self.appID = appID
        self.today = today
        self.lock = lock
        self.keyFile = keyFile
        self.vault = vault
        backUpIfNeeded()
    }

    /// Allows an empty ledger only where nothing was ever saved. Anything else in the folder, such as backups or a
    /// damaged file kept by a recovery that stopped partway, means a ledger is missing. If in doubt, it refuses.
    private static func isUnused(_ folder: URL) throws(StorageError) -> Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { throw .cannotOpen }
        // These are left behind if the app stops while making its very first files.
        let early = [KeyFile.name, SafeFile.unfinishedName(of: KeyFile.name), SafeFile.unfinishedName(of: fileName), ".DS_Store"]
        guard Set(names).isSubset(of: early) else { return false }
        guard names.contains(KeyFile.name) else { return true }
        return KeyFile(in: folder)?.hasLedger == false
    }

    /// Unlocks this folder's key. It must belong to at least one file here. If that isn't the ledger, the ledger is damaged
    /// and its backups are still good.
    private static func unlock(_ folder: URL, _ keeper: any KeyKeeper) throws(StorageError) -> (KeyFile, Vault) {
        let files = lockedFiles(in: folder), keyFile = KeyFile(in: folder)
        if let keyFile, let vault = keyFile.vault(keeper: keeper), files.isEmpty || files.contains(where: { $0.id == vault.id }) {
            return (keyFile, vault)
        }
        // With nothing here to unlock, a code is no help.
        if files.isEmpty, keyFile == nil { throw .missing }
        throw .needsRecoveryCode
    }

    /// The headers of the ledger and its backups, with the ledger first.
    private static func lockedFiles(in folder: URL) -> [(id: Data, recovery: Data)] {
        ([folder.appending(path: fileName)] + Backup.all(in: folder).map(\.file))
            .compactMap(Vault.header(at:))
    }

    /// Kept in memory between saves, so only what changed has to be written into it.
    private func database() throws(StorageError) -> Database {
        if let open { return open }
        let new = try Self.database(holding: ledger)
        open = new
        return new
    }

    private static func database(holding ledger: Ledger) throws(StorageError) -> Database {
        let database = try Database()
        try Schema.prepare(database)
        try database.atomically { () throws(StorageError) in try Schema.replaceEverything(with: ledger, in: database) }
        return database
    }

    func contents() throws(StorageError) -> Data { try database().contents() }

    /// Applies a change and saves it. If the ledger refuses it or it can't be saved, nothing changes.
    public func change(_ work: (inout Ledger) throws -> Void) throws { try change(savingStart: false, work) }

    /// Starts the budget this month without changing anything else. Does nothing if it has already started.
    public func startBudget() throws { try change(savingStart: true) { _ in } }

    /// The start alone isn't a change worth saving, unless it was asked for.
    private func change(savingStart: Bool, _ work: (inout Ledger) throws -> Void) throws {
        backUpIfNeeded()
        var new = ledger
        // The budget starts with the first thing saved, or the first after an upgrade from before there was one.
        func startBudget() { if new.budgetStart == nil { new.resetBudget(from: BudgetMonth(today())) } }
        startBudget()
        let before = new
        try work(&new)
        guard new != (savingStart ? ledger : before) else { return }
        // A budget that has started can't be lost, or it would quietly start again from today.
        guard ledger.budgetStart == nil || new.budgetStart != nil else { throw StorageError.cannotSave }
        startBudget()
        // Saving only adds and updates, so a record dropped here would come back the next time the app opens.
        guard ledger.accounts.keys.allSatisfy({ new.accounts[$0] != nil }),
              ledger.categories.keys.allSatisfy({ new.categories[$0] != nil }),
              ledger.transactions.keys.allSatisfy({ new.transactions[$0] != nil }),
              ledger.bankRows.keys.allSatisfy({ new.bankRows[$0] != nil }),
              ledger.importedFiles.keys.allSatisfy({ new.importedFiles[$0] != nil }),
              ledger.assigned.keys.allSatisfy({ new.assigned[$0] != nil }),
              ledger.importKey == nil || ledger.importKey == new.importKey else { throw StorageError.cannotSave }
        let isFirst = ledger == Ledger()
        try save(new) { database throws(StorageError) in try Schema.save(new, over: ledger, in: database) }
        // Back up the very first data at once. A backup is also how a later loss is noticed.
        if isFirst { backUpIfNeeded() }
    }

    private func save(_ new: Ledger, _ work: (Database) throws(StorageError) -> Void) throws(StorageError) {
        let database = try database()
        try database.atomically { () throws(StorageError) in try work(database) }
        do { try SafeFile.write(vault.lock(database.contents()), to: file) } catch {
            // The database in memory is now ahead of the disk.
            open = nil
            throw error
        }
        ledger = new
    }

    // MARK: Recovery code

    /// False until a code has been shown and kept.
    public var hasRecoveryCode: Bool { keyFile.isCodeKept }

    /// Call once the code has been kept. The key stays the same, so backups made earlier still open with the code they had.
    /// Before the first code, they had one nobody has seen, so those are locked again. Returns false if some couldn't be.
    public func use(_ code: RecoveryCode) throws(StorageError) -> Bool {
        var newVault = vault, newFile = keyFile, didAll = true
        try newVault.use(code)
        // These go first. If the app stops partway, it asks for a code again and repeats them all.
        if !hasRecoveryCode {
            for backup in backups where Vault.header(at: backup.file)?.id == vault.id {
                do { try backup.relock(vault, as: newVault) } catch { didAll = false }
            }
        }
        newFile.update(from: newVault)
        newFile.isCodeKept = true
        try newFile.save(in: folder)
        do { try SafeFile.write(newVault.lock(contents()), to: file) } catch {
            try? keyFile.save(in: folder)
            throw error
        }
        vault = newVault
        keyFile = newFile
        return didAll
    }

    /// Lets this Mac open the saved data again. Any one file the code opens gives the key for all of them.
    public static func unlock(folder: URL, code: RecoveryCode, keeper: any KeyKeeper = SecurityChip()) throws(StorageError) {
        let lock = try FolderLock(folder)
        defer { withExtendedLifetime(lock) {} }
        let files = lockedFiles(in: folder), old = KeyFile(in: folder)
        // The key file is tried last, because it may have been left by another ledger.
        guard var found = files.lazy.compactMap({ Vault(id: $0.id, recovery: $0.recovery, code: code) }).first
                ?? old?.vault(code: code).flatMap({ found in files.isEmpty || files.contains { $0.id == found.id } ? found : nil })
        else { throw .wrongRecoveryCode }
        // An earlier code may have opened an earlier backup. The newest code must keep working, and the key file gets it first.
        let ledger = folder.appending(path: fileName)
        if let old, old.id == found.id {
            found = Vault(id: found.id, key: found.key, recovery: old.recovery)
        } else if let locked = try? Data(contentsOf: ledger), (try? found.unlock(locked)) != nil, let header = Vault.header(of: locked) {
            found = Vault(id: found.id, key: found.key, recovery: header.recovery)
        }
        var new = try KeyFile(found, keeper: keeper)
        new.isCodeKept = true
        new.hasLedger = true
        try new.save(in: folder)
    }

    // MARK: Backups

    public var backups: [Backup] { Backup.all(in: folder) }

    public static func backups(in folder: URL) -> [Backup] { Backup.all(in: folder) }

    /// Keeps the ledger as it was at the start of each day. Runs on opening and before each change,
    /// so an app left open overnight still gets one.
    private func backUpIfNeeded() {
        let day = today()
        // If one can't be renamed, the backup for its day would be skipped later, so say so.
        let problem: StorageError? = Backup.setAsideFuture(in: folder, asOf: day) ? nil : .cannotBackUp
        let backup = Backup.daily(day, in: folder)
        let exists = FileManager.default.fileExists(atPath: backup.file.path)
        guard ledger != Ledger() else { return }
        if exists, backedUp == day {
            backupProblem = problem
            return
        }
        do {
            if exists {
                do {
                    _ = try backup.ledger(vault)
                    backedUp = day
                    backupProblem = problem
                    return
                } catch .lockedElsewhere {
                    // Another key may still open it, so it isn't replaced.
                    throw StorageError.cannotBackUp
                } catch {
                    // One that can't be read is no backup, so it is made again.
                }
            }
            try backup.write(contents(), holding: ledger, vault)
            Backup.removeOld(in: folder, asOf: day)
            backedUp = day
            backupProblem = problem
        } catch { backupProblem = .cannotBackUp }
    }

    public func restore(_ backup: Backup) throws(StorageError) {
        try replaceEverything(with: backup.ledger(vault))
    }

    // MARK: Encrypted export

    public func export(passphrase: String) throws(StorageError) -> Data {
        let file = try EncryptedExport.seal(contents(), passphrase: passphrase, appID: appID)
        // An export nobody can open is worse than none, so prove it opens.
        guard try Backup.ledger(in: EncryptedExport.open(file, passphrase: passphrase, appID: appID)) == ledger else { throw .cannotSave }
        return file
    }

    public func restore(export file: Data, passphrase: String) throws(StorageError) {
        try replaceEverything(with: Backup.ledger(in: EncryptedExport.open(file, passphrase: passphrase, appID: appID)))
    }

    /// Puts a whole new ledger in place of this one, which is backed up first.
    public func startOver(with new: Ledger) throws(StorageError) { try replaceEverything(with: new) }

    /// The new ledger has already been read and checked. The current one is backed up before it is replaced.
    private func replaceEverything(with new: Ledger) throws(StorageError) {
        if ledger != Ledger() {
            try Backup.beforeRestore(today(), in: folder).write(contents(), holding: ledger, vault)
            Backup.removeOld(in: folder, asOf: today())
        }
        try save(new) { database throws(StorageError) in try Schema.replaceEverything(with: new, in: database) }
    }

    // MARK: Recovery

    /// Redacted, because it can hold a passphrase.
    public enum Source: Redacted {
        case backup(Backup)
        case export(Data, passphrase: String)
    }

    /// Starts again from a backup or export, but only when the ledger is damaged, missing or can't be unlocked.
    /// The old file is kept beside the new one. If the key is lost, everything old is moved into one folder together,
    /// because its backups can't be used with the new key.
    public static func recover(from source: Source, folder: URL, appID: String, keeper: any KeyKeeper = SecurityChip(),
                               today: @escaping () -> CalendarDay = { .today() }) throws(StorageError) -> LedgerStore {
        let lock = try FolderLock(folder)
        let problem: StorageError
        do {
            _ = try LedgerStore(folder: folder, appID: appID, keeper: keeper, today: today, lock: lock)
            throw StorageError.notDamaged
        } catch {
            guard let found = error as? StorageError, found.canRecover else { throw (error as? StorageError) ?? .cannotRecover }
            problem = found
        }
        let old = try? unlock(folder, keeper)
        let ledger = switch source {
        case .backup(let backup):
            if let old { try backup.ledger(old.1) } else { throw problem }
        case .export(let file, let passphrase):
            try Backup.ledger(in: EncryptedExport.open(file, passphrase: passphrase, appID: appID))
        }
        let vault: Vault, keyFile: KeyFile
        if let old { (keyFile, vault) = old } else {
            vault = try Vault()
            keyFile = try KeyFile(vault, keeper: keeper)
        }
        // Everything that can fail on its own is done before the old files are touched.
        let locked = try vault.lock(database(holding: ledger).contents())
        let files = FileManager.default
        do {
            // Stopping partway leaves the ledger missing, which is noticed and can be recovered again.
            let kept = "damaged-\(UUID().uuidString)"
            if old == nil {
                let names = try files.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix("damaged-") }
                let aside = folder.appending(path: kept, directoryHint: .isDirectory)
                try files.createDirectory(at: aside, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                // The key goes last. Until then, the files it belongs to still need it.
                for name in names.filter({ $0 != KeyFile.name }) + names.filter({ $0 == KeyFile.name }) {
                    try files.moveItem(at: folder.appending(path: name), to: aside.appending(path: name))
                }
                try keyFile.save(in: folder)
            } else if files.fileExists(atPath: folder.appending(path: fileName).path) {
                try files.moveItem(at: folder.appending(path: fileName), to: folder.appending(path: "\(kept).\(fileExtension)"))
            }
            try SafeFile.write(locked, to: folder.appending(path: fileName))
        } catch { throw .cannotRecover }
        return try LedgerStore(folder: folder, appID: appID, keeper: keeper, today: today, lock: lock)
    }
}
