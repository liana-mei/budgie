import Foundation

extension Money {
    /// Reads what someone typed, such as "1,234.5", "$12" or "-3.20". Nil unless it is an exact amount in cents.
    public init?(typed text: String) {
        var rest = text.trimmingCharacters(in: .whitespaces)[...]
        func drop(_ signs: String) -> Bool {
            guard let first = rest.first, signs.contains(first) else { return false }
            rest = rest.dropFirst()
            return true
        }
        var isNegative = drop("-−")
        _ = drop("$")
        if !isNegative { isNegative = drop("-−") }

        let parts = rest.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count) else { return nil }
        let groups = parts[0].split(separator: ",", omittingEmptySubsequences: false)
        // Commas only every three digits, so "1,5" isn't read as 15.
        guard groups.count == 1 || ((1...3).contains(groups[0].count) && groups.dropFirst().allSatisfy { $0.count == 3 }) else { return nil }
        let whole = groups.joined(), fraction = parts.count == 2 ? String(parts[1]) : ""
        guard !(whole + fraction).isEmpty, (whole + fraction).allSatisfy({ $0.isASCII && $0.isNumber }),
              whole.count <= 12, fraction.count <= 2 else { return nil }
        let cents = (Int(whole) ?? 0) * 100 + (Int(fraction.padding(to: 2)) ?? 0)
        self.init(cents: isNegative ? -cents : cents)
    }

    /// Reads an amount from a bank's file, which may also be "(12.34)", "12.34-" or "+12.34".
    init?(bank text: String) {
        var rest = text.trimmingCharacters(in: .whitespaces)
        var isNegative = false
        if rest.hasPrefix("("), rest.hasSuffix(")") {
            rest = String(rest.dropFirst().dropLast())
            isNegative = true
        } else if rest.hasSuffix("-") {
            rest.removeLast()
            isNegative = true
        } else if rest.hasPrefix("+") {
            rest.removeFirst()
        }
        // Only one way of showing a minus at a time.
        guard let money = Money(typed: rest), money.fitsInLine, !isNegative || !rest.contains("-") else { return nil }
        self = isNegative ? -money : money
    }

    /// The same amount, ready to edit: no dollar sign or commas.
    public var plain: String {
        let size = cents.magnitude, fraction = size % 100
        return "\(cents < 0 ? "-" : "")\(size / 100).\(fraction < 10 ? "0" : "")\(fraction)"
    }
}

private extension String {
    func padding(to length: Int) -> String { self + String(repeating: "0", count: max(0, length - count)) }
}
