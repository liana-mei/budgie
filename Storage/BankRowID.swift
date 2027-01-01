import BudgieCore
import CryptoKit
import Foundation

/// Turns what a bank's row says into an ID. Another device with the same key makes the same one. Without the key,
/// nobody can guess amounts and payees and check them against it.
public struct BankRowID: Redacted {
    public let key: Data

    /// Uses the ledger's key, or a new one before the first import.
    public init(_ key: Data?) {
        self.key = key ?? SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    public func make(_ text: String) -> UUID {
        var bytes = Array(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key)).prefix(16))
        // Marks it as a UUID of the kind whose meaning is up to the app.
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
