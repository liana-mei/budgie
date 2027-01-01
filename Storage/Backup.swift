import BudgieCore
import Foundation

/// A copy of the database inside the app's own protected storage.
public struct Backup: Identifiable, Hashable, Sendable {
    static let dailyKept = 30
    static let beforeRestoreKept = 5
    private static let beforeRestorePrefix = "before-restore-"
    private static let beforeUpgradePrefix = "before-upgrade-"
    private static let otherClockPrefix = "other-clock-"

    let file: URL
    private var name: String { file.deletingPathExtension().lastPathComponent }

    public var id: String { name }
    public var isDaily: Bool { CalendarDay(name) != nil }
    /// Why it was made.
    public var reason: String {
        if isDaily { "Daily" }
        else if name.hasPrefix(Self.beforeUpgradePrefix) { "Before an upgrade" }
        else if name.hasPrefix(Self.otherClockPrefix) { "Daily, but the date may be wrong" }
        else { "Before a restore" }
    }
    /// The day it was made for, like 2001-01-31.
    public var day: String { String(name.suffix(10)) }
    /// The moment the file was written. Nil if it can't be read.
    public var madeAt: Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }
    private var isBeforeRestore: Bool { name.hasPrefix(Self.beforeRestorePrefix) }

    static func folder(in storage: URL) -> URL { storage.appending(path: "Backups", directoryHint: .isDirectory) }

    /// For showing and tidying up. Empty if the folder can't be read, so never use it to pick a new name.
    static func all(in storage: URL) -> [Backup] { (try? list(in: storage)) ?? [] }

    /// Daily ones first, then the others. A folder that isn't there yet has none, but one that can't be read is an error.
    private static func list(in storage: URL) throws(StorageError) -> [Backup] {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder(in: storage), includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile { return [] } catch { throw .cannotBackUp }
        let backups = files.filter { $0.pathExtension == "sqlite" }.map(Backup.init).sorted { $0.name > $1.name }
        return backups.filter(\.isDaily) + backups.filter(\.isBeforeRestore) + backups.filter { $0.name.hasPrefix(beforeUpgradePrefix) }
            + backups.filter { $0.name.hasPrefix(otherClockPrefix) }
    }

    /// A daily backup dated after today was made when the Mac's clock was different. It gives up its name, so the
    /// real day still gets a backup when it comes. Nothing is deleted. Returns false if one couldn't be renamed,
    /// or if the folder can't be read to look for them.
    static func setAsideFuture(in storage: URL, asOf today: CalendarDay) -> Bool {
        guard let backups = try? list(in: storage) else { return false }
        var worked = true
        for backup in backups where backup.isDaily && backup.name > today.text {
            let new = folder(in: storage).appending(path: "\(otherClockPrefix)\(UUID().uuidString)-\(backup.day).sqlite")
            do { try FileManager.default.moveItem(at: backup.file, to: new) } catch { worked = false }
        }
        return worked
    }

    /// Whether a copy from before an upgrade already holds exactly this. An upgrade that keeps failing
    /// would otherwise add another copy each time the app opens.
    static func isKept(_ contents: Data, in storage: URL) -> Bool {
        all(in: storage).contains { $0.name.hasPrefix(beforeUpgradePrefix) && (try? Data(contentsOf: $0.file)) == contents }
    }

    /// The data exactly as an older version of the app left it. These are never removed.
    static func beforeUpgrade(_ day: CalendarDay, in storage: URL) -> Backup {
        Backup(file: folder(in: storage).appending(path: "\(beforeUpgradePrefix)\(UUID().uuidString)-\(day.text).sqlite"))
    }

    static func daily(_ day: CalendarDay, in storage: URL) -> Backup {
        Backup(file: folder(in: storage).appending(path: "\(day.text).sqlite"))
    }

    /// Numbered, so two restores on one day keep both copies.
    static func beforeRestore(_ day: CalendarDay, in storage: URL) throws(StorageError) -> Backup {
        let last = try list(in: storage).filter(\.isBeforeRestore).compactMap { Int($0.name.dropFirst(beforeRestorePrefix.count).prefix(6)) }.max() ?? 0
        let number = String(last + 1)
        let padded = String(repeating: "0", count: max(0, 6 - number.count)) + number
        return Backup(file: folder(in: storage).appending(path: "\(beforeRestorePrefix)\(padded)-\(day.text).sqlite"))
    }

    /// Checks that the copy holds exactly this ledger before and after it reaches the disk.
    /// Only a daily backup may replace a file, because one that can't be read is made again.
    func write(_ contents: Data, holding ledger: Ledger) throws(StorageError) {
        guard isDaily || !FileManager.default.fileExists(atPath: file.path) else { throw .cannotBackUp }
        do {
            guard try Self.ledger(in: contents) == ledger else { throw StorageError.cannotBackUp }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try contents.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            guard try Data(contentsOf: file) == contents else {
                try? FileManager.default.removeItem(at: file)
                throw StorageError.cannotBackUp
            }
        } catch { throw .cannotBackUp }
    }

    func ledger() throws(StorageError) -> Ledger {
        guard let contents = try? Data(contentsOf: file) else { throw .cannotReadFile }
        return try Self.ledger(in: contents)
    }

    static func ledger(in contents: Data) throws(StorageError) -> Ledger {
        let database = try Database(contents: contents)
        try Schema.prepare(database)
        return try Schema.load(database)
    }

    /// Only called after a new backup has been made and checked. Backups dated after today don't count,
    /// so they can't push out good ones.
    static func removeOld(in storage: URL, asOf today: CalendarDay) {
        let backups = all(in: storage)
        let old = backups.filter { $0.isDaily && $0.name <= today.text }.dropFirst(dailyKept) + backups.filter(\.isBeforeRestore).dropFirst(beforeRestoreKept)
        for backup in old { try? FileManager.default.removeItem(at: backup.file) }
    }
}

extension CalendarDay {
    /// Today where you are, always on the ordinary calendar.
    public static func today(_ now: Date = .now, in zone: TimeZone = .current) -> CalendarDay {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        return CalendarDay(year: parts.year!, month: parts.month!, day: parts.day!)!
    }
}
