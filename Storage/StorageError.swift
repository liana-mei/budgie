/// What went wrong with saved data. The cases carry no details, because SQLite and file errors
/// can contain values, names and paths.
public enum StorageError: Error, Hashable, CaseIterable, Sendable {
    case cannotOpen
    case inUse
    case damaged
    case missing
    case notDamaged
    case newerVersion
    case cannotSave
    case cannotBackUp
    case cannotRecover
    case cannotReadFile
    case notAnExport
    case wrongApp
    case wrongPassphrase
    case passphraseTooShort

    /// Whether starting again from a backup or export is the right answer. For anything else, such as
    /// the app already being open, the data is fine and must be left alone.
    public var canRecover: Bool { self == .damaged || self == .missing }

    public var message: String {
        switch self {
        case .cannotOpen: "The saved data couldn't be opened."
        case .inUse: "The app is already open."
        case .damaged: "The saved data is damaged. Restore a backup or an encrypted export."
        case .missing: "The saved data is missing, though this app has saved data before. Restore a backup or an encrypted export."
        case .notDamaged: "The saved data is fine, so nothing was replaced."
        case .newerVersion: "This data was saved by a newer version of the app."
        case .cannotSave: "The change couldn't be saved. Nothing was changed."
        case .cannotBackUp: "The backup couldn't be made."
        case .cannotRecover: "The recovery didn't finish. All your files were kept, so you can try again."
        case .cannotReadFile: "The file couldn't be read."
        case .notAnExport: "This isn't an encrypted export."
        case .wrongApp: "This export came from the other app. Budgie and Budgie Dev never share data."
        case .wrongPassphrase: "The passphrase is wrong, or the file is damaged."
        case .passphraseTooShort: "Use at least \(EncryptedExport.shortestPassphrase) characters."
        }
    }
}
