@testable import BudgieStorage
import CryptoKit
import Foundation

/// Stands in for the security chip, which tests can't reach. Each one acts as a different Mac.
struct FakeKeyKeeper: KeyKeeper {
    private let chip = SymmetricKey(size: .bits256)

    func lock(_ key: SymmetricKey, for id: Data) throws -> Data {
        try AES.GCM.seal(key.withUnsafeBytes { Data($0) }, using: chip, authenticating: id).combined!
    }

    func unlock(_ locked: Data, for id: Data) throws -> SymmetricKey {
        SymmetricKey(data: try AES.GCM.open(AES.GCM.SealedBox(combined: locked), using: chip, authenticating: id))
    }
}
