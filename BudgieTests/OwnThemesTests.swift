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
    func testEditingAReadyMadeThemeMakesACopy() throws {
        let settings = try settings(), editor = ThemeEditor(settings: settings)
        editor.choose(.ready(.nord))
        editor.edit()
        let copy = try XCTUnwrap(editor.current)
        XCTAssertEqual(copy.name, "Nord copy")
        XCTAssertEqual(copy.theme().pageShade, ThemeChoice.nord.theme().pageShade)
        XCTAssertEqual(copy.theme().categoryShades, ThemeChoice.nord.theme().categoryShades)

        // Nothing was changed, so nothing is left behind.
        editor.close()
        XCTAssertEqual(editor.pick, .ready(.nord))
        XCTAssertEqual(editor.own.all, [])

        editor.edit()
        editor.set(.accent, .init(light: 0x112233, dark: 0xAABBCC))
        editor.set(.headings, .serif)
        editor.set(.ledger, .serif)
        editor.close()
        let kept = ThemeEditor(settings: settings)
        XCTAssertEqual(kept.pick, editor.pick)
        XCTAssertEqual(kept.own, editor.own)
        let theme = kept.own.theme(kept.pick, .large)
        XCTAssertEqual(theme.accentShade, .init(light: 0x112233, dark: 0xAABBCC))
        XCTAssertEqual(theme.headerFace, .serif)
        XCTAssertNotEqual(theme.ledgerFace, .serif, "Its digits aren't all equally wide")
        XCTAssertEqual(theme.baseSize, 15)
        XCTAssertEqual(ThemeChoice.nord.theme().accentShade, ThemeEditor(settings: settings).own.theme(.ready(.nord)).accentShade)
    }

    @MainActor
    func testNamesDuplicatesAndDeleting() throws {
        let editor = ThemeEditor(settings: try settings())
        editor.edit()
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
        XCTAssertFalse(editor.isOpen)
        XCTAssertEqual(OwnThemes.clean(String(repeating: "a", count: 90))?.count, OwnTheme.longestName)
    }

    @MainActor
    func testThemeFiles() throws {
        let editor = ThemeEditor(settings: try settings())
        editor.edit()
        editor.type(name: "Fake Theme")
        editor.set(.page, .init(light: 0xFFF0E0, dark: 0x102030))
        let made = try XCTUnwrap(editor.current), file = try made.file(.large)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: file) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["name", "textSize", "colors", "fonts"], "Nothing else goes in a file")

        editor.open(file)
        let opened = try XCTUnwrap(editor.current)
        XCTAssertEqual(editor.own.all.count, 2, "Never replaces one you have")
        XCTAssertEqual(opened.name, "Fake Theme 2")
        XCTAssertEqual(opened.shades, made.shades)
        XCTAssertEqual(opened.faces, made.faces)
        XCTAssertEqual(try OwnTheme.open(file).size, .large)

        let text = String(decoding: file, as: UTF8.self)
        for bad in ["", "{}", text.replacingOccurrences(of: "#FFF0E0", with: "#FFF0"), text.replacingOccurrences(of: "\"page\"", with: "\"other\""),
                    text.replacingOccurrences(of: "Fake Theme", with: " "), text + String(repeating: " ", count: OwnTheme.largestFile)] {
            editor.open(Data(bad.utf8))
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
        editor.edit()
        XCTAssertEqual(editor.pick, .ready(.grey))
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
