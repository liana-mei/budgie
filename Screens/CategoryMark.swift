import BudgieCore
import SwiftUI

/// How a category's color is shown. Kept in the app's own settings, not in the ledger.
enum CategoryLook: String, CaseIterable, Identifiable {
    case badges, dots

    static let settingName = "categoryLook"

    var id: Self { self }
    var name: String {
        switch self {
        case .badges: "Badges"
        case .dots: "Dots"
        }
    }
}

/// A category's name with its color.
struct CategoryMark: View {
    @Environment(\.theme) private var theme
    let look: CategoryLook
    let name: String
    let color: CategoryColor?
    /// For archived ones. Their badges are grey, because quiet text is hard to read on a color.
    var isQuiet = false
    /// At the standard text size.
    var height: CGFloat = 20

    var body: some View {
        switch look {
        case .badges:
            text.padding(.horizontal, 7)
                .frame(height: theme.scaled(height))
                .background { RoundedRectangle(cornerRadius: 5).fill(theme.badge(isQuiet ? nil : color)) }
        case .dots:
            HStack(spacing: 8) {
                CategoryDots(colors: color.map { [$0] } ?? [])
                text
            }
        }
    }

    private var text: some View {
        Text(name).font(theme.ledger).foregroundStyle(isQuiet ? theme.quiet : theme.text).lineLimit(1)
    }
}

/// A color to pick from or look at.
struct ColorCircle: View {
    @Environment(\.theme) private var theme
    let color: CategoryColor

    var body: some View {
        // Your own color could be as pale as the page.
        Circle().fill(theme.category(color)).overlay { if color.hex != nil { Circle().strokeBorder(theme.line) } }
    }
}

extension CategoryColor {
    /// Such as "Sky", or the hex code of your own color.
    var name: String { hex == nil ? rawValue.capitalized : rawValue }
}

/// The colored dots beside a category's name.
struct CategoryDots: View {
    static let size: CGFloat = 8

    @Environment(\.theme) private var theme
    let colors: [CategoryColor]

    var body: some View {
        HStack(spacing: 3) {
            // More than a few would push the names out of the column.
            ForEach(colors.prefix(3), id: \.self) { color in
                ColorCircle(color: color)
                    .frame(width: Self.size, height: Self.size)
            }
        }
        // Keeps the names lined up when one has no color.
        .frame(minWidth: Self.size)
        .accessibilityHidden(true)
    }
}
