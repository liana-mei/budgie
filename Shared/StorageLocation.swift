import Foundation

/// The one folder an app keeps its data in, inside its own protected container.
struct StorageLocation: Equatable {
    let folder: URL

    /// These carry no paths or data, so they are safe to show or log.
    enum Problem: Error, Equatable {
        case wrongAppID
        case outsideContainer
        case cannotCreateFolder
    }

    /// Checks who is running before touching the disk.
    static func prepare(
        for identity: AppIdentity,
        runningAppID: String? = Bundle.main.bundleIdentifier,
        applicationSupport: URL = .applicationSupportDirectory
    ) throws(Problem) -> StorageLocation {
        guard runningAppID == identity.appID else { throw .wrongAppID }
        guard isInsideContainer(applicationSupport, of: identity) else { throw .outsideContainer }

        let folder = applicationSupport.appending(path: identity.appID, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            // The original error names the folder, so it is dropped.
            throw .cannotCreateFolder
        }
        return StorageLocation(folder: folder)
    }

    /// False if the app was built without the App Sandbox, when macOS would not protect its files.
    private static func isInsideContainer(_ url: URL, of identity: AppIdentity) -> Bool {
        let parts = url.standardizedFileURL.pathComponents
        return zip(parts, parts.dropFirst()).contains { $0 == "Containers" && $1 == identity.appID }
    }
}
