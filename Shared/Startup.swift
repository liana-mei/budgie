import Foundation

enum Startup {
    /// Returns the app's storage, or stops the app before it can touch another app's data.
    static func storage(for identity: AppIdentity) -> StorageLocation {
        do {
            return try StorageLocation.prepare(for: identity)
        } catch {
            switch error {
            case .wrongAppID: fatalError("This build has the wrong app ID.")
            case .outsideContainer: fatalError("This build is missing the App Sandbox.")
            case .cannotCreateFolder: fatalError("The storage folder could not be created.")
            }
        }
    }
}
