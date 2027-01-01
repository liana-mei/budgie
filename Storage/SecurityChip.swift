import CryptoKit
import Foundation

/// Locks the ledger's key so that only this Mac can unlock it. Tests use a stand-in, because theirs can't reach the chip.
public protocol KeyKeeper: Sendable {
    func lock(_ key: SymmetricKey, for id: Data) throws -> Data
    func unlock(_ locked: Data, for id: Data) throws -> SymmetricKey
}

/// The Mac's Secure Enclave. Its private key never leaves the chip. What is saved here is useless on any other Mac.
///
/// The Keychain would also check which app is asking, but it doesn't recognise a rebuilt app that has no
/// Apple account behind it. The key can move there later without locking the data again.
public struct SecurityChip: KeyKeeper {
    private struct Saved: Codable {
        var chipKey: Data
        var partner: Data
        var locked: Data
    }

    public init() {}

    public func lock(_ key: SymmetricKey, for id: Data) throws -> Data {
        guard SecureEnclave.isAvailable else { throw StorageError.noChip }
        let chip = try SecureEnclave.P256.KeyAgreement.PrivateKey()
        let partner = P256.KeyAgreement.PrivateKey()
        let shared = try partner.sharedSecretFromKeyAgreement(with: chip.publicKey)
        let locked = try AES.GCM.seal(key.withUnsafeBytes { Data($0) }, using: Self.key(shared, id), authenticating: id)
        return try JSONEncoder().encode(Saved(chipKey: chip.dataRepresentation, partner: partner.publicKey.x963Representation, locked: locked.combined!))
    }

    public func unlock(_ locked: Data, for id: Data) throws -> SymmetricKey {
        let saved = try JSONDecoder().decode(Saved.self, from: locked)
        let chip = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: saved.chipKey)
        let shared = try chip.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: saved.partner))
        return SymmetricKey(data: try AES.GCM.open(AES.GCM.SealedBox(combined: saved.locked), using: Self.key(shared, id), authenticating: id))
    }

    private static func key(_ shared: SharedSecret, _ id: Data) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: id, sharedInfo: Data("Budgie security chip 1".utf8), outputByteCount: 32)
    }
}
