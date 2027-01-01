import Foundation

/// Turns a bank's text into a name people would use. "SQ *FAKE CUP 0423" becomes "Fake Cup".
public enum PayeeText {
    /// What card readers, payment services and banks put in front of the real name.
    private static let starts = [
        "pending", "pos", "pos purchase", "pos debit", "debit card purchase", "card purchase", "visa purchase", "checkcard", "ach debit", "ach credit",
        "purchase authorized on", "recurring payment authorized on", "debit purchase", "sq *", "sqc*", "tst*", "tst *", "sp *", "pp*", "pp *",
        "paypal *", "py *", "google *", "apl*", "apl *", "cko*", "in *", "ic*", "fs *", "zsk*",
    ].sorted { $0.count > $1.count }
    /// Ordinary words that are short or have no vowels, so they aren't taken for initials.
    private static let plainWords: Set = ["st", "dr", "mr", "mrs", "ms", "rd", "blvd", "ltd", "inc", "pkwy", "hwy", "my", "by", "gym", "dry", "sky", "fly", "try", "why"]

    private static let initials: Set = ["atm", "ach"]
    /// Words for a kind of payment, which say nothing about who was paid.
    private static let kinds: Set = [
        "check", "cheque", "chk", "atm", "cash", "withdrawal", "withdraw", "deposit", "transfer", "xfer", "payment", "pymt", "pmt", "purchase", "debit",
        "credit", "card", "ach", "wire", "direct", "online", "mobile", "external", "internal", "bill", "pay", "autopay", "venmo", "zelle", "paypal",
        "app", "to", "from", "pos", "pending", "recurring", "thank", "you", "no", "nbr", "num", "number", "paid", "e", "echeck", "checking", "savings", "account",
        "acct",
    ]
    private static let checks: Set = ["check", "cheque", "chk", "echeck"]

    /// Such as "CHECK 1234" or "ATM WITHDRAWAL". Two that look alike can be to different people, so one's name says nothing about another's.
    public static func isOnlyAKind(_ original: String) -> Bool {
        let words = words(original)
        return !words.isEmpty && words.allSatisfy(kinds.contains)
    }

    private static func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter }.map(String.init) }

    /// The bank's own text if nothing readable would be left.
    public static func clean(_ original: String) -> String {
        let whole = original.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var text = whole
        while let rest = withoutStart(text) { text = rest }
        // The number is the only thing that tells checks apart.
        if isOnlyAKind(text), words(text).contains(where: checks.contains) { return text.split(separator: " ").map(capitalized).joined(separator: " ") }
        // A code after a star is an order number, as in "FAKE MKTP US*2K4AB1".
        var tokens = text.split(separator: " ").map { token -> String in
            let parts = token.split(separator: "*", omittingEmptySubsequences: false)
            return parts.count == 2 && !parts[0].isEmpty && isCode(parts[1]) ? String(parts[0]) : String(token)
        }
        // The first word can be a name such as "1800Fakes", unless what came before it was the bank's.
        let isBanks = text != whole
        tokens = tokens.enumerated().filter { index, token in (index == 0 && !isBanks) || !isCode(token[...]) }.map(\.element)
        while tokens.count > 1, let last = tokens.last, last.allSatisfy({ "-*#.,:/".contains($0) }) || (last.count >= 3 && last.allSatisfy(\.isNumber)) { tokens.removeLast() }
        let name = tokens.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -*#,:/"))
        guard name.count(where: \.isLetter) >= 2, !starts.contains(where: { $0.trimmingCharacters(in: CharacterSet(charactersIn: " *")) == name.lowercased() }) else {
            return whole
        }
        // Text in both cases was written by someone who chose them.
        let isOneCase = name == name.uppercased() || name == name.lowercased()
        return isOneCase ? name.split(separator: " ").map(capitalized).joined(separator: " ") : name
    }

    private static func withoutStart(_ text: String) -> String? {
        let lower = text.lowercased()
        for start in starts where lower.hasPrefix(start) {
            let rest = text.dropFirst(start.count)
            // "POS" must be a word, or "Posh Shop" would lose its start.
            guard start.hasSuffix("*") || rest.first.map({ !$0.isLetter && $0 != "'" && $0 != "&" }) == true else { continue }
            let name = rest.drop { !$0.isLetter && !$0.isNumber }
            if name.contains(where: \.isLetter) { return String(name) }
        }
        return nil
    }

    /// Store, card, phone and order numbers, and dates. Short numbers can be part of a name.
    private static func isCode(_ token: Substring) -> Bool {
        let digits = token.count { $0.isNumber }, letters = token.count(where: \.isLetter)
        if token.hasPrefix("#") { return digits > 0 && letters <= 1 }
        if token == "24/7" { return false }
        if letters == 0 { return digits >= 4 || (digits >= 2 && token.contains("/")) }
        return token.count >= 5 && digits >= 3
    }

    private static func capitalized(_ word: Substring) -> String {
        let lower = word.lowercased(), letters = lower.filter(\.isLetter)
        let hasVowel = letters.contains { "aeiouy".contains($0) }
        // Initials such as a shop's own, or a state.
        if initials.contains(lower) || (!plainWords.contains(lower) && letters.count <= 4 && !letters.isEmpty && !hasVowel) { return word.uppercased() }
        var result = "", isStart = true
        for letter in lower {
            result += isStart ? letter.uppercased() : String(letter)
            isStart = "-&/.(".contains(letter)
        }
        return result
    }
}

/// What to call each payee in a bank's file: the name you gave it before, or the bank's text cleaned up.
public struct PayeeNames: Sendable, Redacted {
    private var chosen: [String: String] = [:]

    public init(_ ledger: Ledger) {
        var latest: [String: (date: CalendarDay, id: String)] = [:]
        for (id, rows) in ledger.importedRows {
            guard let entry = ledger.transactions[id], !entry.isDeleted, !entry.payee.isEmpty, rows[0].name != entry.payee else { continue }
            for row in rows where !PayeeText.isOnlyAKind(row.payee) {
                let key = Self.key(row.payee), this = (entry.date, id.uuid.uuidString)
                // Of the ones you renamed, the one with the latest date decides.
                if !key.isEmpty, latest[key].map({ ($0.date, $0.id) < this }) ?? true {
                    latest[key] = this
                    chosen[key] = entry.payee
                }
            }
        }
    }

    public func name(for original: String) -> String {
        PayeeText.isOnlyAKind(original) ? PayeeText.clean(original) : chosen[Self.key(original)] ?? PayeeText.clean(original)
    }

    private static func key(_ original: String) -> String { PayeeText.clean(original).lowercased() }
}

/// Better names for payees imported earlier that you haven't renamed.
public struct PayeeCleanup: Sendable, Redacted {
    private(set) var transactions: [(before: LedgerTransaction, after: LedgerTransaction)] = []
    private(set) var rows: [(before: BankRow, after: BankRow)] = []

    public var count: Int { transactions.count }

    public init(_ ledger: Ledger) {
        let names = PayeeNames(ledger)
        for (id, rows) in ledger.importedRows {
            guard let before = ledger.transactions[id], !before.isDeleted, rows[0].name == before.payee else { continue }
            var after = before, row = rows[0]
            after.payee = names.name(for: row.payee)
            guard after.payee != before.payee else { continue }
            row.name = after.payee
            transactions.append((before, after))
            self.rows.append((rows[0], row))
        }
    }
}
