import BudgieCore
import Foundation

/// Times as 4:52 PM or 16:52. Kept in the app's own settings, not in the ledger.
enum ClockTime {
    static let settingName = "uses24Hours"

    /// What this Mac uses, until you choose.
    static var macUses24Hours: Bool {
        DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") == false
    }

    static func text(_ date: Date, uses24Hours: Bool, zone: TimeZone = .current) -> String {
        let format = DateFormatter()
        // Otherwise the Mac's own clock setting would win.
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        format.dateFormat = uses24Hours ? "HH:mm" : "h:mm a"
        return format.string(from: date)
    }

    /// Such as "2001-12-31 at 4:52 PM".
    static func moment(_ date: Date, dates: DateStyle, uses24Hours: Bool) -> String {
        "\(dates.text(.today(date))) at \(text(date, uses24Hours: uses24Hours))"
    }
}
