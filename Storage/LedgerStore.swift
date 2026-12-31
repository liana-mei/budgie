import BudgieCore
import Foundation

/// The saved ledger. Every change is on disk before anyone sees it, or it didn't happen.
public final class LedgerStore {
    private static let fileName = "ledger.sqlite"

    public private(set) var ledger: Ledger
    /// Set when the last daily backup failed. The app must show it, but can keep working.
    public private(set) var backupProblem: StorageError?

    /// The day whose backup is known to be good, so it is read only once.
    private var backedUp: CalendarDay?

    private let folder: URL
    private let appID: String
    private let today: () -> CalendarDay
    let database: Database

    /// Opens the ledger in this folder, or starts an empty one if the app has never saved anything.
    public init(folder: URL, appID: String, today: @escaping () -> CalendarDay = { .today() }) throws(StorageError) {
        let file = folder.appending(path: Self.fileName)
        // SQLite treats an empty file as a new database, so it counts as missing here.
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int
        let exists = (size ?? 0) > 0
        if !exists { try Self.requireUnused(folder) }
        database = try Database(file: file, create: !exists)
        if try Schema.needsUpgrade(database) {
            // No backup, no upgrade.
            let old = try database.contents()
            if !Backup.isKept(old, in: folder) {
                try Backup.beforeUpgrade(today(), in: folder).write(old, holding: Backup.ledger(in: old))
            }
        }
        try Schema.prepare(database)
        ledger = try Schema.load(database)
        self.folder = folder
        self.appID = appID
        self.today = today
        backUpIfNeeded()
    }

    /// Allows an empty ledger only where nothing was ever saved. Anything else in the folder, such as backups or a
    /// damaged file kept by a recovery that stopped partway, means a ledger is missing. If in doubt, it refuses.
    private static func requireUnused(_ folder: URL) throws(StorageError) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { throw .cannotOpen }
        // The first two are left behind if the app stops while making its very first file.
        guard Set(names).isSubset(of: [fileName, fileName + "-journal", ".DS_Store"]) else { throw .missing }
    }

    /// Applies a change and saves it. If the ledger refuses it or it can't be saved, nothing changes.
    public func change(_ work: (inout Ledger) throws -> Void) throws {
        backUpIfNeeded()
        var new = ledger
        try work(&new)
        // Saving only adds and updates, so a record dropped here would come back the next time the app opens.
        guard ledger.accounts.keys.allSatisfy({ new.accounts[$0] != nil }),
              ledger.categories.keys.allSatisfy({ new.categories[$0] != nil }),
              ledger.transactions.keys.allSatisfy({ new.transactions[$0] != nil }) else { throw StorageError.cannotSave }
        try database.atomically { () throws(StorageError) in try Schema.save(new, over: ledger, in: database) }
        let isFirst = ledger == Ledger()
        ledger = new
        // Back up the very first data at once. A backup is also how a later loss is noticed.
        if isFirst { backUpIfNeeded() }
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
        // One that can't be read is no backup, so it is made again.
        if exists, (try? backup.ledger()) != nil {
            backedUp = day
            backupProblem = problem
            return
        }
        do {
            try backup.write(database.contents(), holding: ledger)
            Backup.removeOld(in: folder, asOf: day)
            backedUp = day
            backupProblem = problem
        } catch { backupProblem = .cannotBackUp }
    }

    public func restore(_ backup: Backup) throws(StorageError) {
        try replaceEverything(with: backup.ledger())
    }

    // MARK: Encrypted export

    public func export(passphrase: String) throws(StorageError) -> Data {
        let file = try EncryptedExport.seal(database.contents(), passphrase: passphrase, appID: appID)
        // An export nobody can open is worse than none, so prove it opens.
        guard try Backup.ledger(in: EncryptedExport.open(file, passphrase: passphrase, appID: appID)) == ledger else { throw .cannotSave }
        return file
    }

    public func restore(export file: Data, passphrase: String) throws(StorageError) {
        try replaceEverything(with: Backup.ledger(in: EncryptedExport.open(file, passphrase: passphrase, appID: appID)))
    }

    /// The new ledger has already been read and checked. The current one is backed up before it is replaced.
    private func replaceEverything(with new: Ledger) throws(StorageError) {
        if ledger != Ledger() {
            try Backup.beforeRestore(today(), in: folder).write(database.contents(), holding: ledger)
            Backup.removeOld(in: folder, asOf: today())
        }
        try database.atomically { () throws(StorageError) in try Schema.replaceEverything(with: new, in: database) }
        ledger = new
    }

    // MARK: Recovery

    /// Redacted, because it can hold a passphrase.
    public enum Source: Redacted {
        case backup(Backup)
        case export(Data, passphrase: String)
    }

    /// Starts again from a backup or export, but only when the ledger is damaged or missing.
    /// The damaged file is kept beside the new one.
    public static func recover(from source: Source, folder: URL, appID: String,
                               today: @escaping () -> CalendarDay = { .today() }) throws(StorageError) -> LedgerStore {
        try requireRecoverable(folder: folder, appID: appID, today: today)
        let ledger = switch source {
        case .backup(let backup): try backup.ledger()
        case .export(let file, let passphrase):
            try Backup.ledger(in: EncryptedExport.open(file, passphrase: passphrase, appID: appID))
        }
        let files = FileManager.default
        let file = folder.appending(path: fileName)
        let journal = folder.appending(path: fileName + "-journal")
        let fresh = folder.appending(path: "recovering.sqlite")
        do {
            // Finish the new file before touching the old one.
            for old in [fresh, folder.appending(path: "recovering.sqlite-journal")] where files.fileExists(atPath: old.path) {
                try files.removeItem(at: old)
            }
            try write(ledger, to: fresh)
            // The order matters. Without its journal, a half-saved database could pass for a good one, so the
            // database goes first. An old journal would corrupt the new file, so it goes before that arrives.
            // Stopping partway leaves the ledger missing, which is noticed and can be recovered again.
            let kept = "damaged-\(UUID().uuidString).sqlite"
            if files.fileExists(atPath: file.path) { try files.moveItem(at: file, to: folder.appending(path: kept)) }
            if files.fileExists(atPath: journal.path) { try files.moveItem(at: journal, to: folder.appending(path: kept + "-journal")) }
            try files.moveItem(at: fresh, to: file)
        } catch { throw .cannotRecover }
        return try LedgerStore(folder: folder, appID: appID, today: today)
    }

    /// Throws unless the ledger really can't be used.
    private static func requireRecoverable(folder: URL, appID: String, today: @escaping () -> CalendarDay) throws(StorageError) {
        do {
            _ = try LedgerStore(folder: folder, appID: appID, today: today)
        } catch {
            guard error.canRecover else { throw error }
            return
        }
        throw .notDamaged
    }

    /// The database closes when this returns, so the file can then be moved.
    private static func write(_ ledger: Ledger, to file: URL) throws(StorageError) {
        let database = try Database(file: file, create: true)
        try Schema.prepare(database)
        try database.atomically { () throws(StorageError) in try Schema.replaceEverything(with: ledger, in: database) }
    }
}
