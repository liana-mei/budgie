import BudgieCore
import CryptoKit
import Foundation

/// Locks and unlocks the ledger and its backups with one random key.
///
/// Each file starts with a readable header: a marker, which key it uses, and a copy of that key that only the
/// recovery code opens. So any one file and the code are enough to get the data back. The rest is the database,
/// compressed and then encrypted with AES-256-GCM. LZ4 isn't the smallest, but it is fast enough for every save. Changing any byte makes the file unreadable.
struct Vault: Redacted {
    private static let marker = Data("BUDGIE-LOCKED-1\n".utf8)
    private static let idSize = 16
    /// A 32-byte key, with its 12-byte nonce and 16-byte tag.
    private static let recoverySize = 60
    private static let headerSize = marker.count + idSize + recoverySize

    /// Says which key a file uses. It isn't secret.
    let id: Data
    let key: SymmetricKey
    /// The key, locked with the recovery code.
    private(set) var recovery: Data

    /// A new key. It starts with a code nobody has seen, until one is shown and kept.
    init() throws(StorageError) {
        id = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        key = SymmetricKey(size: .bits256)
        recovery = Data()
        try use(RecoveryCode())
    }

    init(id: Data, key: SymmetricKey, recovery: Data) {
        self.id = id
        self.key = key
        self.recovery = recovery
    }

    /// Nil if the code is for something else.
    init?(id: Data, recovery: Data, code: RecoveryCode) {
        guard let box = try? AES.GCM.SealedBox(combined: recovery),
              let key = try? AES.GCM.open(box, using: code.key(for: id), authenticating: id) else { return nil }
        self.init(id: id, key: SymmetricKey(data: key), recovery: recovery)
    }

    mutating func use(_ code: RecoveryCode) throws(StorageError) {
        guard let box = try? AES.GCM.seal(key.withUnsafeBytes { Data($0) }, using: code.key(for: id), authenticating: id).combined
        else { throw .cannotSave }
        recovery = box
    }

    func lock(_ contents: Data) throws(StorageError) -> Data {
        let header = Self.marker + id + recovery
        guard let small = try? (contents as NSData).compressed(using: .lz4) as Data,
              let box = try? AES.GCM.seal(small, using: key, authenticating: header).combined else { throw .cannotSave }
        return header + box
    }

    func unlock(_ file: Data) throws(StorageError) -> Data {
        guard let header = Self.header(of: file) else { throw .damaged }
        guard header.id == id else { throw .lockedElsewhere }
        guard let box = try? AES.GCM.SealedBox(combined: file.dropFirst(Self.headerSize)),
              let small = try? AES.GCM.open(box, using: key, authenticating: file.prefix(Self.headerSize)),
              let contents = try? (small as NSData).decompressed(using: .lz4) as Data else { throw .damaged }
        return contents
    }

    /// Nil if this isn't a locked file.
    static func header(of file: Data) -> (id: Data, recovery: Data)? {
        guard file.starts(with: marker), file.count > headerSize else { return nil }
        let rest = file.dropFirst(marker.count)
        return (Data(rest.prefix(idSize)), Data(rest.dropFirst(idSize).prefix(recoverySize)))
    }

    /// Reads no more of the file than it needs.
    static func header(at file: URL) -> (id: Data, recovery: Data)? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: headerSize + 1)).flatMap(header(of:))
    }
}

/// The small file beside the ledger that lets this Mac open it without asking for the code.
struct KeyFile: Codable, Redacted {
    static let name = "ledger.key"

    let id: Data
    private(set) var recovery: Data
    private var locked: Data
    /// False until the recovery code has been shown and kept.
    var isCodeKept = false
    /// False until the first ledger is on disk, so stopping before then doesn't look like a lost ledger.
    var hasLedger = false

    init(_ vault: Vault, keeper: any KeyKeeper) throws(StorageError) {
        id = vault.id
        recovery = vault.recovery
        do { locked = try keeper.lock(vault.key, for: vault.id) } catch { throw (error as? StorageError) ?? .noChip }
        // A key that can't be unlocked again would lose the data.
        guard (try? keeper.unlock(locked, for: id)) == vault.key else { throw .noChip }
    }

    /// Nil if it is missing or unreadable.
    init?(in folder: URL) {
        guard let data = try? Data(contentsOf: folder.appending(path: Self.name)),
              let found = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = found
    }

    func vault(keeper: any KeyKeeper) -> Vault? {
        (try? keeper.unlock(locked, for: id)).map { Vault(id: id, key: $0, recovery: recovery) }
    }

    func vault(code: RecoveryCode) -> Vault? { Vault(id: id, recovery: recovery, code: code) }

    /// Keeps the same key, with its new recovery code.
    mutating func update(from vault: Vault) { recovery = vault.recovery }

    func save(in folder: URL) throws(StorageError) {
        guard let data = try? JSONEncoder().encode(self) else { throw .cannotSave }
        try SafeFile.write(data, to: folder.appending(path: Self.name))
    }
}
