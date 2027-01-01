import BudgieCore
import SwiftUI

/// A made-up register in the theme's light colors, with its dark ones below a slanted line.
struct ThemePreview: View {
    @Environment(\.theme) private var theme

    var body: some View {
        // Takes the space it is given and cuts off the rest, so it never makes the window taller.
        GeometryReader { space in
            let rows = PreviewRows(height: space.size.height, theme: theme)
            PreviewPage(size: space.size, rows: rows.count, selected: 0).environment(\.theme, theme.showing(\.light))
            PreviewPage(size: space.size, rows: rows.count, selected: rows.count - 1).environment(\.theme, theme.showing(\.dark))
                .clipShape(LowerPart(right: rows.middle, left: min(rows.middle + space.size.height * 0.2, space.size.height * 0.9)))
        }
        .clipShape(.rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(theme.line) }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the theme in light and dark")
    }
}

/// The whole rows that fit, and where half of them end. Both halves then show money in and money out at any size.
private struct PreviewRows {
    let count: Int
    let middle: CGFloat

    @MainActor init(height: CGFloat, theme: Theme) {
        // About what the banner, title and column names take up.
        let top = 50 + theme.scaled(62), row = theme.scaled(26) + 1
        count = max(4, Int((height - top) / row))
        middle = top + row * CGFloat(count / 2)
    }
}

/// Everything below a line between two heights, one on each edge.
private struct LowerPart: Shape {
    let right: CGFloat
    let left: CGFloat

    func path(in rect: CGRect) -> Path {
        Path {
            $0.move(to: CGPoint(x: rect.maxX, y: right))
            $0.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            $0.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            $0.addLine(to: CGPoint(x: rect.minX, y: left))
            $0.closeSubpath()
        }
    }
}

private struct PreviewPage: View {
    private static let categories: [(name: String, color: CategoryColor?)] = [
        ("Groceries", .moss), ("Salary", nil), ("Dining", .amber), ("Rent", .violet), ("Fun", .rose), ("Transport", .sky),
        ("Household", .lagoon), ("Clothing", .plum), ("Health", .brick), ("Gifts", .rose), ("Travel", .sky), ("Garden", .moss),
    ]
    /// Money in and money out, taking turns down the rows.
    private static let samples = [Money(cents: -2_000), Money(cents: 5_000)]

    @Environment(\.theme) private var theme
    @AppStorage(CategoryLook.settingName) private var look = CategoryLook.badges
    let size: CGSize
    let rows: Int
    let selected: Int

    private var sidebarWidth: CGFloat { min(theme.scaled(130), (size.width * 0.3).rounded()) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: sidebarWidth)
            Rectangle().fill(theme.line).frame(width: 1)
            register
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .background(theme.page)
        .clipped()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CASH").foregroundStyle(theme.accent)
            Text("Checking")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .background(theme.selection)
                .overlay(alignment: .leading) { Rectangle().fill(theme.accent).frame(width: 3) }
                .padding(-6)
            Text("Savings")
            Text("CREDIT").foregroundStyle(theme.accent)
            Text("Card")
            Spacer(minLength: 0)
            Label("Settings", systemImage: "gearshape").foregroundStyle(theme.quiet)
        }
        .font(theme.navigation)
        .foregroundStyle(theme.text)
        .lineLimit(1)
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.sidebar)
    }

    private var register: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Banner").font(theme.body).foregroundStyle(theme.quiet).frame(maxWidth: .infinity).padding(8).background(theme.banner)
            Text("Checking").font(theme.title).foregroundStyle(theme.text).padding(14)
            row { Text("Category") } amount: { Text("Amount") }.foregroundStyle(theme.quiet)
            // One more, cut off by the edge, so there is no gap.
            ForEach(0...rows, id: \.self) { index in
                let money = Self.samples[index % 2]
                line
                row { category(Self.categories[index % Self.categories.count]) } amount: { Text(money.dollars).foregroundStyle(theme.money(money.cents)) }
                    .background(index == selected ? theme.selection : theme.page)
            }
            line
            Spacer(minLength: 0)
        }
        .foregroundStyle(theme.text)
        .frame(width: max(0, size.width - sidebarWidth - 1), height: size.height, alignment: .top)
        .clipped()
    }

    private var line: some View { Rectangle().fill(theme.line).frame(height: 1) }

    @ViewBuilder private func category(_ item: (name: String, color: CategoryColor?)) -> some View {
        switch look {
        case .badges: CategoryMark(look: look, name: item.name, color: item.color)
        case .dots:
            HStack(spacing: 6) {
                CategoryDots(colors: item.color.map { [$0] } ?? [])
                Text(item.name)
            }
        }
    }

    private func row(@ViewBuilder _ category: () -> some View, @ViewBuilder amount: () -> some View) -> some View {
        HStack(spacing: 10) {
            category().frame(maxWidth: .infinity, alignment: .leading)
            amount().fixedSize().frame(width: theme.amountWidth(10), alignment: .trailing)
        }
        .font(theme.ledger)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: theme.scaled(26))
    }
}
