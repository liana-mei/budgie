import AppKit
import BudgieCore
import SwiftUI
import XCTest

final class ScreensTests: XCTestCase {
    func testDollars() {
        for (cents, text) in [(0, "$0.00"), (5, "$0.05"), (-5, "−$0.05"), (123_456_789, "$1,234,567.89"), (-100, "−$1.00")] {
            XCTAssertEqual(Money(cents: cents).dollars, text)
        }
        XCTAssertEqual(Money(cents: -123_450).size, "$1,234.50")
    }

    func testGroupsAddUpToNetWorth() throws {
        var ledger = try FakeDataGenerator(seed: 1).year()
        XCTAssertEqual(AccountGroup.all(in: ledger).map(\.name), ["Cash", "Credit", "Tracking"])
        try ledger.setArchived(true, ledger.accounts.values.first { $0.kind == .brokerage }!.id)
        let groups = AccountGroup.all(in: ledger)
        XCTAssertEqual(groups.map(\.name), ["Cash", "Credit", "Archived"])
        XCTAssertEqual(groups.map(\.total).total(), ledger.netWorth())
    }

    func testSearch() throws {
        var ledger = Ledger()
        let card = Account(name: "Fake Card", kind: .creditCard), food = BudgetCategory(name: "Fake Food")
        try ledger.add(card)
        try ledger.add(food)
        try ledger.add(LedgerTransaction(date: CalendarDay("2001-02-03")!, payee: "Fake Café", memo: "Fake note", account: card.id,
                                         splits: [Split(food.id, Money(cents: 123_450))]))
        let rows = ledger.register(), row = try XCTUnwrap(rows.first)
        let search = RegisterSearch(rows, dates: try XCTUnwrap(DateStyle(rawValue: "mmm d yyyy")))
        for found in ["", "cafe", "FOOD", "note", "1234.5", "$1,234.50", "2001-02", "Feb", "cafe food", " card "] {
            XCTAssertEqual(search.rows(matching: found), rows, found)
        }
        for missed in ["rent", "cafe rent", "99", "cardfake"] { XCTAssertEqual(search.rows(matching: missed), [], missed) }
        // The row being edited stays in the list.
        XCTAssertEqual(search.rows(matching: "rent", keeping: row.id), rows)
    }

    /// Checks the font on this Mac, or the one that stands in for it.
    func testTheLedgerFontLinesUp() {
        guard case .named(let name) = Theme().ledgerFace else { return XCTFail("Name a font with equal-width digits") }
        let installed = Theme.isInstalled(name) ? NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: name]), size: 13) : nil
        let font = installed ?? .monospacedSystemFont(ofSize: 13, weight: .regular)
        let widths = Set("0123456789".map { NSAttributedString(string: String($0), attributes: [.font: font]).size().width })
        XCTAssertEqual(widths.count, 1)
    }

    func testTimes() {
        let zone = TimeZone(identifier: "UTC")!
        // Hours and minutes since 2001 began.
        for (hour, minute, twelve, full) in [(0, 0, "12:00 AM", "00:00"), (9, 5, "9:05 AM", "09:05"), (12, 0, "12:00 PM", "12:00"), (16, 52, "4:52 PM", "16:52")] {
            let date = Date(timeIntervalSinceReferenceDate: Double(hour * 3600 + minute * 60))
            XCTAssertEqual(ClockTime.text(date, uses24Hours: false, zone: zone), twelve)
            XCTAssertEqual(ClockTime.text(date, uses24Hours: true, zone: zone), full)
        }
    }

    func testAMissingFontIsNoticed() {
        XCTAssertTrue(Theme.isInstalled("Menlo"))
        XCTAssertFalse(Theme.isInstalled("Fake Font"))
    }

    /// Small text needs a contrast of 4.5 to be easy to read.
    func testColorsAreReadable() {
        func brightness(_ hex: UInt32) -> Double {
            let parts = [16, 8, 0].map { shift -> Double in
                let c = Double(hex >> UInt32(shift) & 0xFF) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        func contrast(_ a: UInt32, _ b: UInt32) -> Double {
            let (x, y) = (brightness(a), brightness(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        for choice in ThemeChoice.allCases {
            let theme = choice.theme()
            for shade in [theme.textShade, theme.quietShade, theme.accentShade, theme.moneyInShade, theme.moneyOutShade] {
                // White and macOS's dark background, the banner, the row being typed and the page.
                for (light, dark) in [(0xFFFFFF, 0x1E1E1E), (theme.bannerShade.light, theme.bannerShade.dark), (theme.sidebarShade.light, theme.sidebarShade.dark),
                                      (theme.selectionShade.light, theme.selectionShade.dark), (theme.pageShade.light, theme.pageShade.dark)] as [(UInt32, UInt32)] {
                    XCTAssertGreaterThan(contrast(shade.light, light), 4.5, choice.name)
                    XCTAssertGreaterThan(contrast(shade.dark, dark), 4.5, choice.name)
                }
            }
            // Names on badges, which mix the color with what is behind.
            func mix(_ top: UInt32, _ under: UInt32) -> UInt32 {
                [16, 8, 0].reduce(0) { sum, shift in
                    let (a, b) = (Double(top >> UInt32(shift) & 0xFF), Double(under >> UInt32(shift) & 0xFF))
                    return sum | UInt32(a * theme.badgeStrength + b * (1 - theme.badgeStrength)) << UInt32(shift)
                }
            }
            for shade in theme.categoryShades.values + [0x000000, 0xFFFFFF].map({ Theme.Shade(light: $0, dark: $0) }) {
                for page in [theme.pageShade, theme.selectionShade] {
                    XCTAssertGreaterThan(contrast(theme.textShade.light, mix(shade.light, page.light)), 4.5, choice.name)
                    XCTAssertGreaterThan(contrast(theme.textShade.dark, mix(shade.dark, page.dark)), 4.5, choice.name)
                }
            }
            // A dot isn't text, so 3 is enough.
            XCTAssertEqual(Set(theme.categoryShades.keys), Set(CategoryColor.standard))
            for shade in theme.categoryShades.values {
                for page in [theme.pageShade, theme.selectionShade] {
                    XCTAssertGreaterThan(contrast(shade.light, page.light), 3)
                    XCTAssertGreaterThan(contrast(shade.dark, page.dark), 3)
                }
            }
        }
    }

    func testTheGreyThemeIsTheStartingOne() {
        let grey = ThemeChoice.grey.theme(), start = Theme()
        for color in [\Theme.textShade, \.quietShade, \.accentShade, \.moneyInShade, \.moneyOutShade, \.pageShade] {
            XCTAssertEqual(grey[keyPath: color], start[keyPath: color])
        }
        XCTAssertEqual(grey.categoryShades, start.categoryShades)
        XCTAssertEqual(Set(ThemeChoice.allCases.map { $0.theme().pageShade }).count, ThemeChoice.allCases.count)
    }

    func testSizesFollowTheText() {
        for size in TextSize.allCases {
            let theme = ThemeChoice.grey.theme(size), font = theme.ledgerField
            XCTAssertEqual(font.pointSize, CGFloat(size.rawValue))
            XCTAssertLessThan(font.ascender - font.descender + font.leading, theme.scaled(22), "Text fits its box")
        }
        XCTAssertEqual(ThemeChoice.grey.theme().scaled(26), 26)
    }

    /// Right up to the window's edges, with the title bar see-through so the theme shows behind it.
    @MainActor
    func testTheSidebarFillsItsSideOfTheWindow() throws {
        let names = ["sidebarWidth", "showsSidebar"], saved = names.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (name, value) in zip(names, saved) { UserDefaults.standard.set(value, forKey: name) } }
        final class Mark: NSView {}
        struct Marked: NSViewRepresentable {
            func makeNSView(context: Context) -> Mark { Mark() }
            func updateNSView(_ view: Mark, context: Context) {}
        }
        func marks(_ view: NSView) -> [NSView] { (view is Mark ? [view] : []) + view.subviews.flatMap(marks) }
        // The last two are damaged.
        for (wanted, width) in [(300.0, 300.0), (10, 250), (9_000, 400), (.nan, 280)] {
            UserDefaults.standard.set(wanted, forKey: names[0])
            UserDefaults.standard.set(true, forKey: names[1])
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1_000, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SidebarLayout { Marked().ignoresSafeArea() } detail: { Text("Fake") })
            window.setContentSize(.init(width: 1_000, height: 400))
            RunLoop.main.run(until: .now + 0.2)
            let root = try XCTUnwrap(window.contentView), side = try XCTUnwrap(marks(root).first)
            let frame = side.convert(side.bounds, to: root)
            XCTAssertEqual(frame.minX, 0)
            XCTAssertEqual(frame.width, width)
            XCTAssertEqual(frame.height, root.bounds.height)
            XCTAssertTrue(window.titlebarAppearsTransparent)
            window.contentView = nil
        }
    }

    @MainActor
    func testTheModeCoversTheWholeApp() {
        defer { ThemeMode.match.apply() }
        ThemeMode.dark.apply()
        XCTAssertEqual(NSApplication.shared.appearance?.name, .darkAqua)
        ThemeMode.light.apply()
        XCTAssertEqual(NSApplication.shared.appearance?.name, .aqua)
        ThemeMode.match.apply()
        XCTAssertNil(NSApplication.shared.appearance)
    }
}
