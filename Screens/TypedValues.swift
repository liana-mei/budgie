import BudgieCore
import Foundation

extension Money {
    /// Reads what someone typed, such as "1,234.5", "$12" or "-3.20". Nil unless it is an exact amount in cents.
    init?(typed text: String) {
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

    /// The same amount, ready to edit: no dollar sign or commas.
    var plain: String {
        let size = cents.magnitude, fraction = size % 100
        return "\(cents < 0 ? "-" : "")\(size / 100).\(fraction < 10 ? "0" : "")\(fraction)"
    }
}

private extension String {
    func padding(to length: Int) -> String { self + String(repeating: "0", count: max(0, length - count)) }
}

extension CalendarDay {
    /// Reads "2001-01-31", "1/31/2001", "1/31/01", "1/31" or just "31". Missing parts come from another date.
    init?(typed text: String, near other: CalendarDay) {
        let parts = text.split(omittingEmptySubsequences: false) { "/-. ".contains($0) }
        guard (1...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.count <= 4 && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        switch numbers.count {
        case 1: self.init(year: other.year, month: other.month, day: numbers[0])
        case 2: self.init(year: other.year, month: numbers[0], day: numbers[1])
        default:
            if parts[0].count == 4 {
                self.init(year: numbers[0], month: numbers[1], day: numbers[2])
            } else if parts[2].count == 2 {
                self.init(year: 2000 + numbers[2], month: numbers[0], day: numbers[1])
            } else if parts[2].count == 4 {
                self.init(year: numbers[2], month: numbers[0], day: numbers[1])
            } else {
                return nil
            }
        }
    }
}
