import AppKit
import Foundation
import UniformTypeIdentifiers

/// Choosing a theme, and changing your own. Every change is saved and shown at once.
@MainActor
final class ThemeEditor: ObservableObject {
    @Published private(set) var own: OwnThemes
    @Published private(set) var pick: ThemePick
    @Published private(set) var isOpen = false
    /// What is in the name box while it can't be used, such as when it is empty.
    @Published private(set) var typedName: String?
    @Published private(set) var problem: String?
    @Published private(set) var fileProblem: String?
    @Published var isDeleting = false

    private let settings: UserDefaults
    /// A copy just made, and what it was made from. Closing it unchanged takes it away again.
    private var fresh: (copy: OwnTheme, from: ThemePick)?

    init(settings: UserDefaults = .standard) {
        self.settings = settings
        own = settings.string(forKey: OwnThemes.settingName).flatMap(OwnThemes.init) ?? OwnThemes()
        pick = settings.string(forKey: ThemePick.settingName).flatMap(ThemePick.init) ?? .ready(.grey)
    }

    /// Your own theme in use. Nil for a ready-made one.
    var current: OwnTheme? { if case .own(let id) = pick { own[id] } else { nil } }
    private var size: TextSize { TextSize(rawValue: settings.integer(forKey: TextSize.settingName)) ?? .standard }

    private func save() {
        settings.set(own.rawValue, forKey: OwnThemes.settingName)
        settings.set(pick.rawValue, forKey: ThemePick.settingName)
    }

    func choose(_ new: ThemePick) {
        guard new != pick else { return }
        close()
        pick = new
        fileProblem = nil
        save()
    }

    // MARK: The panel

    /// A ready-made theme never changes, so this makes a copy of it.
    func edit() {
        if current == nil {
            guard case .ready(let choice) = pick else { return choose(.ready(.grey)) }
            addCopy(of: choice.theme(), named: choice.name)
        }
        isOpen = true
    }

    func close() {
        if let fresh, own[fresh.copy.id] == fresh.copy {
            own.all.removeAll { $0.id == fresh.copy.id }
            if pick == .own(fresh.copy.id) { pick = fresh.from }
            save()
        }
        fresh = nil
        isOpen = false
        isDeleting = false
        (typedName, problem) = (nil, nil)
    }

    func duplicate() {
        guard let current else { return }
        fresh = nil
        addCopy(of: current.theme(), named: current.name)
    }

    private func addCopy(of theme: Theme, named name: String) {
        let copy = OwnTheme(name: own.freeName(OwnThemes.clean(name.hasSuffix(" copy") ? name : name + " copy") ?? name), from: theme)
        fresh = (copy, pick)
        own.all.append(copy)
        pick = .own(copy.id)
        (typedName, problem, fileProblem) = (nil, nil, nil)
        save()
    }

    func delete() {
        guard let current else { return }
        fresh = nil
        own.all.removeAll { $0.id == current.id }
        pick = .ready(.grey)
        close()
        save()
    }

    private func change(_ work: (inout OwnTheme) -> Void) {
        guard let index = own.all.firstIndex(where: { .own($0.id) == pick }) else { return }
        work(&own.all[index])
        save()
    }

    func type(name text: String) {
        typedName = text
        guard let name = OwnThemes.clean(text) else { return problem = "Enter a name." }
        guard !own.isTaken(name, besides: current?.id) else { return problem = "Another theme has this name." }
        problem = nil
        change { $0.name = name }
    }

    /// Puts the last name that worked back in the box.
    func finishName() { (typedName, problem) = (nil, nil) }

    func set(_ part: ThemePart, _ shade: Theme.Shade) { change { $0[part] = shade } }
    func set(_ font: ThemeFont, _ face: Theme.Typeface) { change { $0[font] = face } }

    // MARK: Files

    private static let fileType = UTType(filenameExtension: OwnTheme.fileEnding).map { [$0] } ?? []

    func saveFile() {
        guard let current, let data = try? current.file(size) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = Self.fileType
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = current.name.map { "/:".contains($0) ? "-" : String($0) }.joined() + "." + OwnTheme.fileEnding
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            problem = nil
        } catch { problem = "The file couldn't be saved." }
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.fileType
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Never reads more than a theme could need.
        guard let file = try? FileHandle(forReadingFrom: url), let data = try? file.read(upToCount: OwnTheme.largestFile + 1) else {
            return fileProblem = "The file couldn't be read."
        }
        open(data)
    }

    func open(_ data: Data) {
        do {
            var (theme, size) = try OwnTheme.open(data)
            close()
            theme.name = own.freeName(theme.name)
            own.all.append(theme)
            pick = .own(theme.id)
            fileProblem = nil
            save()
            if let size { settings.set(size.rawValue, forKey: TextSize.settingName) }
        } catch { fileProblem = "That isn't a Budgie theme file, or it is damaged." }
    }
}
