import BudgieCore
import CryptoKit
import Foundation

/// Opens the saved data when this Mac's security chip can't. It is shown once and never saved.
///
/// It has 24 random characters, or 120 bits, so unlike a passphrase it can't be guessed.
public struct RecoveryCode: Equatable, Sendable, Redacted {
    /// No I, L, O or U, which are easy to misread.
    private static let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let length = 24

    private let characters: String

    /// Six groups of four. Only for showing on screen.
    public var text: String {
        stride(from: 0, to: Self.length, by: 4).map { String(characters.dropFirst($0).prefix(4)) }.joined(separator: "-")
    }

    public init() {
        var random = SystemRandomNumberGenerator()
        characters = String((0..<Self.length).map { _ in Self.letters.randomElement(using: &random)! })
    }

    /// Reads a typed code. Spaces, dashes and lower case don't matter, and look-alike letters are understood.
    public init?(typed: String) {
        let alike: [Character: Character] = ["O": "0", "I": "1", "L": "1"]
        let found = typed.uppercased().filter { !$0.isWhitespace && !"-–—".contains($0) }.map { alike[$0] ?? $0 }
        guard found.count == Self.length, found.allSatisfy(Self.letters.contains) else { return nil }
        characters = String(found)
    }

    func key(for id: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(characters.utf8)), salt: id,
                               info: Data("Budgie recovery code 1".utf8), outputByteCount: 32)
    }
}
