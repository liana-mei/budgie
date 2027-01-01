import BudgieCore
import CommonCrypto
import CryptoKit
import Foundation

/// One file locked with a passphrase, for keeping somewhere other than this Mac.
///
/// It starts with a readable header: a marker, the number of key rounds, a random salt and the app's ID.
/// The rest is the database, encrypted with AES-256-GCM. The header is authenticated, so changing any
/// byte of the file makes it unreadable. There is no way in without the passphrase.
public enum EncryptedExport {
    public static let shortestPassphrase = 12
    public static let fileExtension = "budgie"

    /// A suggested name, like "Fake Ledger-2001-01-31-165230.budgie", using the time where you are.
    /// The time has no colons, because file names can't.
    public static func fileName(ledger: String, at now: Date = .now, in zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute, .second], from: now)
        let time = [parts.hour!, parts.minute!, parts.second!].map { $0 < 10 ? "0\($0)" : "\($0)" }.joined()
        let safe = ledger.map { "/:".contains($0) ? "-" : String($0) }.joined()
        return "\(safe)-\(CalendarDay.today(now, in: zone).text)-\(time).\(fileExtension)"
    }

    private static let marker = Data("BUDGIE-EXPORT-1\n".utf8)
    private static let saltSize = 16
    static let rounds: UInt32 = 600_000
    /// Refuses a file asking for so many rounds that the app would hang, or so few that it isn't one of ours.
    private static let allowedRounds: ClosedRange<UInt32> = 600_000...10_000_000

    static func seal(_ contents: Data, passphrase: String, appID: String) throws(StorageError) -> Data {
        guard passphrase.count >= shortestPassphrase else { throw .passphraseTooShort }
        let id = Data(appID.utf8)
        guard id.count <= UInt8.max else { throw .cannotSave }
        var random = SystemRandomNumberGenerator()
        let salt = Data((0..<saltSize).map { _ in UInt8.random(in: .min ... .max, using: &random) })
        let header = marker + withUnsafeBytes(of: rounds.bigEndian) { Data($0) } + salt + [UInt8(id.count)] + id
        guard let key = key(passphrase, salt, rounds),
              let box = try? AES.GCM.seal(contents, using: key, authenticating: header).combined else { throw .cannotSave }
        return header + box
    }

    static func open(_ file: Data, passphrase: String, appID: String) throws(StorageError) -> Data {
        let file = Data(file)
        let idStart = marker.count + 4 + saltSize + 1
        guard file.starts(with: marker), file.count > idStart else { throw .notAnExport }
        let rounds = file[marker.count..<marker.count + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let salt = file[marker.count + 4..<idStart - 1]
        let bodyStart = idStart + Int(file[idStart - 1])
        guard allowedRounds.contains(rounds), file.count > bodyStart else { throw .notAnExport }
        guard file[idStart..<bodyStart] == Data(appID.utf8) else { throw .wrongApp }
        guard let key = key(passphrase, Data(salt), rounds), let box = try? AES.GCM.SealedBox(combined: file[bodyStart...]),
              let contents = try? AES.GCM.open(box, using: key, authenticating: file[..<bodyStart]) else { throw .wrongPassphrase }
        return contents
    }

    /// PBKDF2, which makes each guess at the passphrase slow.
    private static func key(_ passphrase: String, _ salt: Data, _ rounds: UInt32) -> SymmetricKey? {
        // The same accented letter can be typed as different bytes on different keyboards.
        let phrase = Array(passphrase.precomposedStringWithCanonicalMapping.utf8)
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES256)
        defer { memset_s(&key, key.count, 0, key.count) }
        let status = phrase.withUnsafeBytes { phrase in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), phrase.bindMemory(to: CChar.self).baseAddress, phrase.count,
                Array(salt), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &key, key.count)
        }
        return status == kCCSuccess ? SymmetricKey(data: key) : nil
    }
}
