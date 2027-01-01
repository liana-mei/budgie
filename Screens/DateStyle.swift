import BudgieCore

/// How dates are shown and typed, such as "mm/dd/yy" or "dd mmm yyyy". Saved data always uses 2001-01-31.
struct DateStyle: RawRepresentable, Hashable {
    static let settingName = "dateStyle"

    struct Problem: Error, Equatable {
        let message: String
    }

    private enum Part: Hashable {
        case day(padded: Bool)
        case month(Month)
        case year(digits: Int)
        case mark(String)

        enum Month { case number, padded, short, long }
    }
    private enum Kind { case day, month, year }

    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
                                 "November", "December"]
    private static let marks: Set<Character> = [" ", "/", "-", ".", ","]

    let rawValue: String
    private let parts: [Part]

    init() {
        rawValue = "yyyy-mm-dd"
        parts = [.year(digits: 4), .mark("-"), .month(.padded), .mark("-"), .day(padded: true)]
    }

    init?(rawValue: String) {
        guard let style = try? DateStyle(typed: rawValue) else { return nil }
        self = style
    }

    /// Reads what someone typed in Settings, or says what to fix.
    init(typed text: String) throws(Problem) {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard text.count <= 20 else { throw Problem(message: "That's too long.") }
        var parts: [Part] = []
        var rest = text[...]
        while let first = rest.first {
            let run = String(rest.prefix { $0 == first })
            if Self.marks.contains(first) {
                let mark = String(rest.prefix { Self.marks.contains($0) })
                guard Self.isSeparator(mark) else { throw Problem(message: "Use one space, slash, dash, dot or comma between parts.") }
                parts.append(.mark(mark))
                rest = rest.dropFirst(mark.count)
                continue
            }
            // Otherwise "dmyyyy" would show dates nobody could read back.
            if case .mark? = parts.last {} else if !parts.isEmpty { throw Problem(message: "Put a space or a mark such as / between the parts.") }
            switch run {
            case "d": parts.append(.day(padded: false))
            case "dd": parts.append(.day(padded: true))
            case "m": parts.append(.month(.number))
            case "mm": parts.append(.month(.padded))
            case "mmm": parts.append(.month(.short))
            case "mmmm": parts.append(.month(.long))
            case "yy": parts.append(.year(digits: 2))
            case "yyyy": parts.append(.year(digits: 4))
            default: throw Problem(message: "Use d or dd for the day, m to mmmm for the month, and yy or yyyy for the year.")
            }
            rest = rest.dropFirst(run.count)
        }
        guard Self.kinds(parts).count == 3, Set(Self.kinds(parts)).count == 3 else { throw Problem(message: "Include the day, month and year once each.") }
        if case .mark? = parts.first { throw Problem(message: "Start with the day, month or year.") }
        if case .mark? = parts.last { throw Problem(message: "End with the day, month or year.") }
        rawValue = text
        self.parts = parts
    }

    /// One mark, with spaces allowed around it, or a single space.
    private static func isSeparator(_ text: String) -> Bool {
        text == " " || (text.filter { $0 != " " }.count == 1 && text.count <= 3)
    }

    private static func kinds(_ parts: [Part]) -> [Kind] {
        parts.compactMap {
            switch $0 {
            case .day: .day
            case .month: .month
            case .year: .year
            case .mark: nil
            }
        }
    }

    // MARK: Showing

    func text(_ date: CalendarDay) -> String {
        func padded(_ number: Int, _ width: Int) -> String {
            let digits = String(number)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return parts.map { part in
            switch part {
            case .day(let isPadded): isPadded ? padded(date.day, 2) : String(date.day)
            case .month(.number): String(date.month)
            case .month(.padded): padded(date.month, 2)
            case .month(.short): String(Self.months[date.month - 1].prefix(3))
            case .month(.long): Self.months[date.month - 1]
            case .year(let digits): digits == 2 ? padded(date.year % 100, 2) : padded(date.year, 4)
            case .mark(let mark): mark
            }
        }.joined()
    }

    /// The most characters a date can take, so its column always fits.
    var longest: Int {
        parts.map { part in
            switch part {
            case .day, .month(.number), .month(.padded): 2
            case .month(.short): 3
            case .month(.long): 9
            case .year(let digits): digits
            case .mark(let mark): mark.count
            }
        }.reduce(0, +)
    }

    // MARK: Reading

    /// Reads a typed date. Numbers are taken in this style's order, so "3/6" is 3 June when the day comes first.
    /// Month names always work, and so does a four-digit year first. Missing parts come from the other date.
    /// A two-digit year is the one closest to `century`, or to the other date if that isn't given.
    func date(typed text: String, near other: CalendarDay, century: CalendarDay? = nil) -> CalendarDay? {
        var words: [String] = []
        var rest = text.trimmingCharacters(in: .whitespaces)[...]
        while let first = rest.first {
            let isNumber = first.isASCII && first.isNumber
            let run = rest.prefix { isNumber ? $0.isASCII && $0.isNumber : $0.isASCII && $0.isLetter }
            guard !run.isEmpty else { return nil }
            words.append(String(run))
            rest = rest.dropFirst(run.count)
            let mark = rest.prefix { Self.marks.contains($0) }
            guard mark.isEmpty || (Self.isSeparator(String(mark)) && mark.count < rest.count) else { return nil }
            rest = rest.dropFirst(mark.count)
        }
        guard (1...3).contains(words.count) else { return nil }

        var month: Int?
        var numbers: [(text: String, value: Int)] = []
        for word in words {
            if let value = Int(word) {
                numbers.append((word, value))
            } else {
                let matches = Self.months.indices.filter { word.count >= 3 && Self.months[$0].lowercased().hasPrefix(word.lowercased()) }
                guard month == nil, matches.count == 1 else { return nil }
                month = matches[0] + 1
            }
        }
        var order = Self.kinds(parts).filter { month == nil || $0 != .month }
        if let year = numbers.firstIndex(where: { $0.text.count == 4 }) {
            // A four-digit year can't be anything else. The rest keep their order, except after a year, where the month comes first.
            let others = order.filter { $0 != .year }
            order = year == 0 && month == nil && order.first != .year ? [.year, .month, .day] : others
            if year != 0 || order.first != .year { order.insert(.year, at: min(year, order.count)) }
        }
        // Without a four-digit year, "1/31/01" and "31 jan 01" aren't in a form that has one, so the year is last as usual.
        if numbers.count == order.count, parts.contains(.year(digits: 4)), !numbers.contains(where: { $0.text.count == 4 }) {
            order = order.filter { $0 != .year } + [.year]
        }
        switch numbers.count {
        case 1: order = order.contains(.year) && numbers[0].text.count == 4 ? [] : [.day]
        case 2 where month == nil: order = order.filter { $0 != .year }
        default: break
        }
        guard order.count == numbers.count else { return nil }

        var (day, year) = (other.day, other.year)
        var hasDay = false
        for (kind, number) in zip(order, numbers) {
            guard number.text.count <= 2 || (kind == .year && number.text.count == 4) else { return nil }
            switch kind {
            case .day: (day, hasDay) = (number.value, true)
            case .month: month = number.value
            case .year:
                guard number.text.count != 1 else { return nil }
                year = number.text.count == 4 ? number.value : Self.year(endingIn: number.value, near: (century ?? other).year)
            }
        }
        return hasDay ? CalendarDay(year: year, month: month ?? other.month, day: day) : nil
    }

    /// The closest year with those last two digits, so "99" near 2001 is 1999.
    private static func year(endingIn digits: Int, near other: Int) -> Int {
        let base = other - other % 100 + digits
        return [base - 100, base, base + 100].min { abs($0 - other) < abs($1 - other) } ?? base
    }
}
