import Foundation

/// Which of the two apps is running. Each app target names its own identity in code,
/// and startup checks that the built app really has that ID.
enum AppIdentity: String, CaseIterable {
    case budgie = "io.github.liana-mei.budgie"
    case budgieDev = "io.github.liana-mei.budgie.dev"

    var appID: String { rawValue }
}
