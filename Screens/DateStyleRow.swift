import BudgieCore
import SwiftUI

/// What is typed in the date format box. It may be unfinished, and the last one that worked stays in use until it isn't.
@MainActor
final class DateStyleTyping: ObservableObject {
    @Published var text: String?
}

/// Where dates get their look. Shows today's date in the format, or what to fix.
struct DateStyleRow: View {
    @Environment(\.theme) private var theme
    @ObservedObject var typing: DateStyleTyping
    @Binding var dates: DateStyle
    let today: CalendarDay

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            LabeledContent {
                TextField("Date format", text: Binding { typing.text ?? dates.rawValue } set: { type($0) }, prompt: Text(DateStyle().rawValue))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
            } label: {
                HStack(spacing: 6) {
                    Text("Date format")
                    HoverNote(text: Self.help, isWarning: false)
                }
            }
            if let problem {
                Text(problem).foregroundStyle(theme.moneyOut)
            } else {
                Text(dates.text(today)).foregroundStyle(theme.quiet)
            }
        }
    }

    private static let help = """
        d or dd: day
        m or mm: month number
        mmm: Jan
        mmmm: January
        yy or yyyy: year

        Typed dates are read in the same order.
        """

    private var problem: String? {
        guard let text = typing.text else { return nil }
        do throws(DateStyle.Problem) {
            _ = try DateStyle(typed: text)
            return nil
        } catch { return error.message }
    }

    private func type(_ text: String) {
        typing.text = text
        if let style = DateStyle(rawValue: text), style != dates { dates = style }
    }
}
