import AppKit
import Foundation
import UniformTypeIdentifiers

/// Choosing a theme, and changing it. Every change is saved and shown at once.
@MainActor
final class ThemeEditor: ObservableObject {
    @Published private(set) var own: OwnThemes
    @Published private(set) var pick: ThemePick
    /// The color being changed.
    @Published private(set) var open: Dot?
    /// Which colors the preview shows. Nil until one is picked.
    @Published var previewsDark: Bool?
    /// What is in the name box while it can't be used, such as when it is empty.
    @Published private(set) var typedName: String?
    @Published private(set) var problem: String?
    @Published private(set) var fileProblem: String?
    @Published var isDeleting = false

    struct Dot: Equatable {
        let part: ThemePart
        let isDark: Bool
    }

    private let settings: UserDefaults

    init(settings: UserDefaults = .standard) {
        self.settings = settings
        own = settings.string(forKey: OwnThemes.settingName).flatMap(OwnThemes.init) ?? OwnThemes()
        pick = settings.string(forKey: ThemePick.settingName).flatMap(ThemePick.init) ?? .ready(.grey)
    }

    /// Your own theme in use. Nil for a ready-made one.
    var current: OwnTheme? { if case .own(let id) = pick { own[id] } else { nil } }
    /// The ready-made theme in use, or the starting one if the theme that was chosen is gone.
    private var ready: ThemeChoice { if case .ready(let choice) = pick { choice } else { .grey } }
    /// The theme in use, as colors and fonts that can be changed.
    var shown: OwnTheme { current ?? OwnTheme(name: ready.name, from: own.theme(pick)) }
    private var size: TextSize { TextSize(rawValue: settings.integer(forKey: TextSize.settingName)) ?? .standard }

    private func save() {
        settings.set(own.rawValue, forKey: OwnThemes.settingName)
        settings.set(pick.rawValue, forKey: ThemePick.settingName)
    }

    func choose(_ new: ThemePick) {
        guard new != pick else { return }
        pick = new
        open = nil
        isDeleting = false
        (typedName, problem, fileProblem) = (nil, nil, nil)
        save()
    }

    // MARK: Changing it

    func duplicate() { addCopy() }

    private func addCopy() {
        let name = current?.name ?? ready.name
        let copy = OwnTheme(name: own.freeName(OwnThemes.clean(name.hasSuffix(" copy") ? name : name + " copy") ?? name), from: own.theme(pick))
        own.all.append(copy)
        pick = .own(copy.id)
        (typedName, problem, fileProblem) = (nil, nil, nil)
        save()
    }

    func delete() {
        guard let current else { return }
        own.all.removeAll { $0.id == current.id }
        choose(.ready(.grey))
    }

    /// Ready-made themes never change, so the first change to one makes a copy.
    private func change(_ work: (inout OwnTheme) -> Void) {
        if current == nil {
            let before = OwnTheme(name: "", from: own.theme(pick))
            var after = before
            work(&after)
            guard after != before else { return }
            addCopy()
        }
        guard let index = own.all.firstIndex(where: { .own($0.id) == pick }) else { return }
        work(&own.all[index])
        save()
    }

    func type(name text: String) {
        // Ready-made themes keep their names.
        guard let current else { return }
        typedName = text
        guard let name = OwnThemes.clean(text) else { return problem = "Enter a name." }
        guard !own.isTaken(name, besides: current.id) else { return problem = "Another theme has this name." }
        problem = nil
        change { $0.name = name }
    }

    /// Puts the last name that worked back in the box.
    func finishName() { (typedName, problem) = (nil, nil) }

    /// Opens a color and shows its side in the preview, or closes it if it is open.
    func toggle(_ dot: Dot) {
        open = open == dot ? nil : dot
        if open != nil { previewsDark = dot.isDark }
    }

    func hex(_ dot: Dot) -> UInt32 { dot.isDark ? shown[dot.part].dark : shown[dot.part].light }

    func set(_ dot: Dot, _ hex: UInt32) {
        change {
            let old = $0[dot.part]
            $0[dot.part] = .init(light: dot.isDark ? old.light : hex, dark: dot.isDark ? hex : old.dark)
        }
    }

    func set(_ font: ThemeFont, _ face: Theme.Typeface) { change { $0[font] = face } }

    // MARK: Files

    private static let fileType = UTType(filenameExtension: OwnTheme.fileEnding).map { [$0] } ?? []

    func saveFile() {
        let theme = shown
        guard let data = try? theme.file(size) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = Self.fileType
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = theme.name.map { "/:".contains($0) ? "-" : String($0) }.joined() + "." + OwnTheme.fileEnding
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            fileProblem = nil
        } catch { fileProblem = "The file couldn't be saved." }
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.fileType
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Never reads more than a theme could need.
        guard let file = try? FileHandle(forReadingFrom: url), let data = try? file.read(upToCount: OwnTheme.largestFile + 1) else {
            return fileProblem = "The file couldn't be read."
        }
        openFile(data)
    }

    func openFile(_ data: Data) {
        do {
            var (theme, size) = try OwnTheme.open(data)
            theme.name = own.freeName(theme.name)
            own.all.append(theme)
            choose(.own(theme.id))
            if let size { settings.set(size.rawValue, forKey: TextSize.settingName) }
        } catch { fileProblem = "That isn't a Budgie theme file, or it is damaged." }
    }
}
