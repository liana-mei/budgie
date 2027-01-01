import BudgieCore
import XCTest

final class OwnThemesTests: XCTestCase {
    private let settingsName = "fake.themes"

    @MainActor private func settings() throws -> UserDefaults {
        let settings = try XCTUnwrap(UserDefaults(suiteName: settingsName))
        settings.removePersistentDomain(forName: settingsName)
        return settings
    }

    override func tearDown() {
        UserDefaults(suiteName: settingsName)?.removePersistentDomain(forName: settingsName)
        super.tearDown()
    }

    func testNotesOpenBesideTheirIcon() {
        let size = CGSize(width: 300, height: 80), screen = CGRect(x: 0, y: 0, width: 1_000, height: 700)
        func place(_ x: Double, _ y: Double) -> CGRect { HoverArea.Area.place(size, by: CGRect(x: x, y: y, width: 20, height: 20), in: screen) }
        XCTAssertEqual(place(500, 300), CGRect(x: 360, y: 322, width: 300, height: 80))
        XCTAssertEqual(place(500, 650).maxY, 648, "No room above, so below")
        XCTAssertEqual(place(5, 300).minX, 0)
        XCTAssertEqual(place(980, 300).maxX, 1_000)
    }

    @MainActor
    func testChangingAReadyMadeThemeMakesACopy() throws {
        let settings = try settings(), editor = ThemeEditor(settings: settings), accent = ThemeEditor.Dot(part: .accent, isDark: false)
        editor.choose(.ready(.nord))
        // Opening a color, or setting what is already there, changes nothing.
        editor.toggle(accent)
        XCTAssertEqual(editor.open, accent)
        editor.set(accent, editor.hex(accent))
        editor.set(.ledger, .serif)
        editor.type(name: "Fake Theme")
        XCTAssertEqual(editor.pick, .ready(.nord))
        XCTAssertEqual(editor.own.all, [])

        editor.set(accent, 0x112233)
        XCTAssertEqual(editor.open, accent, "Stays open, so it can be changed again")
        editor.set(accent, 0x112244)
        editor.set(.init(part: .accent, isDark: true), 0xAABBCC)
        editor.set(.headings, .serif)
        XCTAssertEqual(editor.own.all.map(\.name), ["Nord copy"])
        let kept = ThemeEditor(settings: settings)
        XCTAssertEqual(kept.pick, editor.pick)
        XCTAssertEqual(kept.own, editor.own)
        let theme = kept.own.theme(kept.pick, .large), nord = ThemeChoice.nord.theme()
        XCTAssertEqual(theme.accentShade, .init(light: 0x112244, dark: 0xAABBCC))
        XCTAssertEqual(theme.pageShade, nord.pageShade)
        XCTAssertEqual(theme.categoryShades, nord.categoryShades)
        XCTAssertEqual(theme.headerFace, .serif)
        XCTAssertNotEqual(theme.ledgerFace, .serif, "Its digits aren't all equally wide")
        XCTAssertEqual(theme.baseSize, 15)
        XCTAssertNotEqual(nord.accentShade, theme.accentShade)

        XCTAssertEqual(editor.previewsDark, false)
        editor.toggle(accent)
        XCTAssertNil(editor.open)
        editor.toggle(.init(part: .accent, isDark: true))
        XCTAssertEqual(editor.previewsDark, true, "The preview shows the color being changed")
        editor.choose(.ready(.nord))
        XCTAssertNil(editor.open)
        XCTAssertEqual(editor.own.all.count, 1, "Your copy stays")
    }

    func testThePreviewShowsOneSide() {
        let theme = ThemeChoice.gruvbox.theme()
        for (side, other) in [(\Theme.Shade.light, \Theme.Shade.dark), (\.dark, \.light)] {
            let half = theme.showing(side)
            for part in ThemePart.allCases {
                XCTAssertEqual(half[keyPath: part.shade][keyPath: side], theme[keyPath: part.shade][keyPath: side])
                XCTAssertEqual(half[keyPath: part.shade][keyPath: other], theme[keyPath: part.shade][keyPath: side])
            }
            XCTAssertEqual(half.categoryShades[.sky]?[keyPath: other], theme.categoryShades[.sky]?[keyPath: side])
        }
    }

    @MainActor
    func testNamesDuplicatesAndDeleting() throws {
        let editor = ThemeEditor(settings: try settings())
        editor.duplicate()
        editor.type(name: "  Fake   Theme ")
        XCTAssertEqual(editor.current?.name, "Fake Theme")
        for (bad, problem) in [("  ", "Enter a name."), ("gruvbox", "Another theme has this name.")] {
            editor.type(name: bad)
            XCTAssertEqual(editor.problem, problem)
            XCTAssertEqual(editor.typedName, bad)
            XCTAssertEqual(editor.current?.name, "Fake Theme")
        }
        editor.finishName()
        XCTAssertNil(editor.problem)
        editor.duplicate()
        XCTAssertEqual(editor.own.all.map(\.name), ["Fake Theme", "Fake Theme copy"])
        editor.type(name: "Fake Other")
        editor.duplicate()
        editor.duplicate()
        XCTAssertEqual(editor.own.all.map(\.name), ["Fake Theme", "Fake Other", "Fake Other copy", "Fake Other copy 2"])
        editor.delete()
        XCTAssertEqual(editor.own.all.count, 3)
        XCTAssertEqual(editor.pick, .ready(.grey))
        XCTAssertEqual(OwnThemes.clean(String(repeating: "a", count: 90))?.count, OwnTheme.longestName)
    }

    @MainActor
    func testThemeFiles() throws {
        let editor = ThemeEditor(settings: try settings())
        editor.set(.init(part: .page, isDark: false), 0xFFF0E0)
        editor.type(name: "Fake Theme")
        let made = try XCTUnwrap(editor.current), file = try made.file(.large)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: file) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["name", "textSize", "colors", "fonts"], "Nothing else goes in a file")

        editor.openFile(file)
        let opened = try XCTUnwrap(editor.current)
        XCTAssertEqual(editor.own.all.count, 2, "Never replaces one you have")
        XCTAssertEqual(opened.name, "Fake Theme 2")
        XCTAssertEqual(opened.shades, made.shades)
        XCTAssertEqual(opened.faces, made.faces)
        XCTAssertEqual(try OwnTheme.open(file).size, .large)

        let text = String(decoding: file, as: UTF8.self)
        for bad in ["", "{}", text.replacingOccurrences(of: "#FFF0E0", with: "#FFF0"), text.replacingOccurrences(of: "\"page\"", with: "\"other\""),
                    text.replacingOccurrences(of: "Fake Theme", with: " "), text + String(repeating: " ", count: OwnTheme.largestFile)] {
            editor.openFile(Data(bad.utf8))
            XCTAssertNotNil(editor.fileProblem)
            XCTAssertEqual(editor.current, opened, "Nothing changes")
        }
        // A ledger font with uneven digits is replaced.
        let uneven = text.replacingOccurrences(of: #""ledger" : "Azeret Mono""#, with: #""ledger" : "System Serif""#)
        XCTAssertNotEqual(uneven, text)
        XCTAssertEqual(try OwnTheme.open(Data(uneven.utf8)).theme[.ledger], .mono)
    }

    @MainActor
    func testDamagedOrMissingChoicesFallBack() throws {
        let settings = try settings()
        settings.set("not themes", forKey: OwnThemes.settingName)
        settings.set(UUID().uuidString, forKey: ThemePick.settingName)
        let editor = ThemeEditor(settings: settings)
        XCTAssertEqual(editor.own.all, [])
        XCTAssertEqual(editor.own.theme(editor.pick).pageShade, Theme().pageShade)
        XCTAssertEqual(editor.shown.name, "Grey")
        editor.set(.init(part: .text, isDark: false), 0x101010)
        XCTAssertEqual(editor.current?.name, "Grey copy")
        XCTAssertNil(ThemePick(rawValue: "other"))
    }

    func testWarningsForColorsThatAreHardToRead() {
        for choice in ThemeChoice.allCases {
            for part in ThemePart.allCases { XCTAssertNil(part.warning(in: choice.theme()), "\(choice.name) \(part.name)") }
        }
        var own = OwnTheme(name: "Fake Theme", from: Theme())
        own[.text] = .init(light: 0xEEEEEE, dark: 0xE6E7E9)
        XCTAssertEqual(own.theme().textShade.light, 0xEEEEEE, "Your color is kept as it is")
        XCTAssertEqual(ThemePart.text.warning(in: own.theme()), "Hard to read on:\nLight: page, sidebar, banner, selected row")
        XCTAssertNil(ThemePart.quiet.warning(in: own.theme()))
        XCTAssertNil(ThemePart.line.warning(in: own.theme()))
    }

    func testLedgerFontsHaveEvenDigits() {
        XCTAssertTrue(Theme.hasEvenDigits("Menlo"))
        XCTAssertFalse(Theme.hasEvenDigits("Fake Font"))
        XCTAssertTrue(Theme.ledgerFamilies.contains("Menlo"))
        XCTAssertLessThan(Theme.ledgerFamilies.count, Theme.families.count)
        for face in [Theme.Typeface.sans, .serif, .mono, .named("Menlo"), .named("Fake Font")] {
            var theme = Theme()
            (theme.headerFace, theme.ledgerFace) = (face, face)
            XCTAssertEqual(theme.bodyField.pointSize, 13)
            XCTAssertEqual(Theme.Typeface(saved: face.saved), face)
        }
    }
}
