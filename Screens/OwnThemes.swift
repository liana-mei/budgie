import BudgieCore
import Foundation

/// The colors you can change in a theme, in the order they are listed.
enum ThemePart: String, CaseIterable {
    case text, quiet, accent, moneyIn, moneyOut, page, sidebar, banner, selection, line

    var name: String {
        switch self {
        case .text: "Text"
        case .quiet: "Quiet text"
        case .accent: "Accent"
        case .moneyIn: "Money in"
        case .moneyOut: "Money out"
        case .page: "Page"
        case .sidebar: "Sidebar"
        case .banner: "Banner"
        case .selection: "Selected row"
        case .line: "Lines"
        }
    }

    var shade: WritableKeyPath<Theme, Theme.Shade> {
        switch self {
        case .text: \.textShade
        case .quiet: \.quietShade
        case .accent: \.accentShade
        case .moneyIn: \.moneyInShade
        case .moneyOut: \.moneyOutShade
        case .page: \.pageShade
        case .sidebar: \.sidebarShade
        case .banner: \.bannerShade
        case .selection: \.selectionShade
        case .line: \.lineShade
        }
    }

    private var isText: Bool { [.text, .quiet, .accent, .moneyIn, .moneyOut].contains(self) }

    /// What is wrong with a text color, or nil if it can be read everywhere it is used.
    func warning(in theme: Theme) -> String? {
        guard isText else { return nil }
        let color = theme[keyPath: shade], behind = [ThemePart.page, .sidebar, .banner, .selection]
        func names(_ side: KeyPath<Theme.Shade, UInt32>) -> [String] {
            behind.filter { Theme.Shade.contrast(color[keyPath: side], theme[keyPath: $0.shade][keyPath: side]) < 4.5 }.map { $0.name.lowercased() }
        }
        let lines = [("Light", names(\.light)), ("Dark", names(\.dark))].filter { !$0.1.isEmpty }.map { "\($0.0): \($0.1.joined(separator: ", "))" }
        return lines.isEmpty ? nil : "Hard to read on:\n" + lines.joined(separator: "\n")
    }
}

enum ThemeFont: String, CaseIterable {
    case sidebar, headings, ledger

    var name: String {
        switch self {
        case .sidebar: "Sidebar"
        case .headings: "Headings and controls"
        case .ledger: "Ledger"
        }
    }

    var face: WritableKeyPath<Theme, Theme.Typeface> {
        switch self {
        case .sidebar: \.navigationFace
        case .headings: \.headerFace
        case .ledger: \.ledgerFace
        }
    }

    /// Amounts only line up if every digit is equally wide.
    func allows(_ face: Theme.Typeface) -> Bool {
        guard self == .ledger else { return true }
        return switch face {
        case .sans, .serif: false
        case .mono: true
        // One that isn't installed is replaced by the Mac's monospaced font.
        case .named(let family): !Theme.isInstalled(family) || Theme.hasEvenDigits(family)
        }
    }
}

/// A theme you made. Holds only colors and fonts.
struct OwnTheme: Identifiable, Hashable {
    static let longestName = 40

    let id: UUID
    var name: String
    private(set) var shades: [ThemePart: Theme.Shade]
    private(set) var faces: [ThemeFont: Theme.Typeface]

    init(id: UUID = UUID(), name: String, from theme: Theme) {
        self.id = id
        self.name = name
        shades = Dictionary(uniqueKeysWithValues: ThemePart.allCases.map { ($0, theme[keyPath: $0.shade]) })
        faces = Dictionary(uniqueKeysWithValues: ThemeFont.allCases.map { ($0, theme[keyPath: $0.face]) })
    }

    subscript(part: ThemePart) -> Theme.Shade {
        get { shades[part] ?? Theme()[keyPath: part.shade] }
        set { shades[part] = newValue }
    }

    subscript(font: ThemeFont) -> Theme.Typeface {
        get { faces[font] ?? Theme()[keyPath: font.face] }
        set { if font.allows(newValue) { faces[font] = newValue } }
    }

    /// Your colors are used exactly as they are, even ones that are hard to read.
    func theme(_ size: TextSize = .standard) -> Theme {
        var theme = Theme()
        for part in ThemePart.allCases { theme[keyPath: part.shade] = self[part] }
        for font in ThemeFont.allCases { theme[keyPath: font.face] = self[font] }
        theme.baseSize = CGFloat(size.rawValue)
        return theme.suitingCategories()
    }
}

// MARK: Saving

/// How a theme is written down, in the app's settings and in theme files.
private struct ThemeFile: Codable {
    struct Pair: Codable {
        let light: String
        let dark: String
    }

    var id: UUID?
    let name: String
    var textSize: Int?
    let colors: [String: Pair]
    let fonts: [String: String]

    init(_ own: OwnTheme) {
        name = own.name
        func hex(_ value: UInt32) -> String { String(format: "#%06X", value) }
        colors = Dictionary(uniqueKeysWithValues: ThemePart.allCases.map { ($0.rawValue, Pair(light: hex(own[$0].light), dark: hex(own[$0].dark))) })
        fonts = Dictionary(uniqueKeysWithValues: ThemeFont.allCases.map { ($0.rawValue, own[$0].saved) })
    }

    /// Nil unless every color is there.
    var own: OwnTheme? {
        guard let name = OwnThemes.clean(name) else { return nil }
        var new = OwnTheme(id: id ?? UUID(), name: name, from: Theme())
        for part in ThemePart.allCases {
            guard let pair = colors[part.rawValue], let light = CategoryColor(hex: pair.light)?.hex, let dark = CategoryColor(hex: pair.dark)?.hex else { return nil }
            new[part] = .init(light: light, dark: dark)
        }
        for font in ThemeFont.allCases {
            if let face = fonts[font.rawValue].flatMap(Theme.Typeface.init(saved:)) { new[font] = font.allows(face) ? face : .mono }
        }
        return new
    }
}

extension Theme.Typeface {
    private static let system: [(name: String, face: Self)] = [("System", .sans), ("System Serif", .serif), ("System Mono", .mono)]
    static let systemChoices = system

    var saved: String {
        if case .named(let family) = self { return family }
        return Self.system.first { $0.face == self }?.name ?? ""
    }

    init?(saved: String) {
        guard !saved.isEmpty, saved.count <= 100 else { return nil }
        self = Self.system.first { $0.name == saved }?.face ?? .named(saved)
    }
}

extension OwnTheme {
    static let fileEnding = "budgietheme"
    static let largestFile = 64_000

    struct NotATheme: Error {}

    func file(_ size: TextSize) throws -> Data {
        var file = ThemeFile(self)
        file.textSize = size.rawValue
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(file)
    }

    /// A new theme each time, so opening a file never changes one you have.
    static func open(_ data: Data) throws(NotATheme) -> (theme: OwnTheme, size: TextSize?) {
        guard data.count <= largestFile, var file = try? JSONDecoder().decode(ThemeFile.self, from: data) else { throw NotATheme() }
        file.id = nil
        guard let own = file.own else { throw NotATheme() }
        return (own, file.textSize.flatMap(TextSize.init))
    }
}

/// All the themes you made. Kept in the app's own settings, not in the ledger.
struct OwnThemes: RawRepresentable, Equatable {
    static let settingName = "ownThemes"

    var all: [OwnTheme] = []

    init() {}

    init?(rawValue: String) {
        guard let files = try? JSONDecoder().decode([ThemeFile].self, from: Data(rawValue.utf8)) else { return nil }
        for own in files.compactMap(\.own) where self[own.id] == nil { all.append(own) }
    }

    var rawValue: String {
        let files = all.map { own in
            var file = ThemeFile(own)
            file.id = own.id
            return file
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(files)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    subscript(id: UUID) -> OwnTheme? { all.first { $0.id == id } }

    /// One that is gone shows as the starting theme.
    func theme(_ pick: ThemePick, _ size: TextSize = .standard) -> Theme {
        switch pick {
        case .ready(let choice): choice.theme(size)
        case .own(let id): self[id]?.theme(size) ?? ThemeChoice.grey.theme(size)
        }
    }

    /// On one line and not too long. Nil if nothing is left.
    static func clean(_ name: String) -> String? {
        let words = name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(OwnTheme.longestName)
        return words.isEmpty ? nil : String(words)
    }

    func isTaken(_ name: String, besides id: UUID? = nil) -> Bool {
        let names = ThemeChoice.allCases.map(\.name) + all.filter { $0.id != id }.map(\.name)
        return names.contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    /// The name itself if it is free, or with a number after it.
    func freeName(_ name: String) -> String {
        guard isTaken(name) else { return name }
        for number in 2... {
            let new = "\(name.prefix(OwnTheme.longestName - 5)) \(number)"
            if !isTaken(new) { return new }
        }
        return name
    }
}

/// The theme in use, ready-made or your own.
enum ThemePick: RawRepresentable, Hashable {
    static let settingName = "theme"

    case ready(ThemeChoice)
    case own(UUID)

    init?(rawValue: String) {
        if let choice = ThemeChoice(rawValue: rawValue) { self = .ready(choice) } else if let id = UUID(uuidString: rawValue) { self = .own(id) } else { return nil }
    }

    var rawValue: String {
        switch self {
        case .ready(let choice): choice.rawValue
        case .own(let id): id.uuidString
        }
    }
}
