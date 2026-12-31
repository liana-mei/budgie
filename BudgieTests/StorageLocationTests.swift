import XCTest

final class StorageLocationTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    /// A stand-in for an app's container, so tests never touch a real one.
    private func support(_ id: String) -> URL {
        root.appending(path: "Containers/\(id)/Data/Library/Application Support")
    }

    func testEachAppGetsItsOwnPrivateFolder() throws {
        let folders = try AppIdentity.allCases.map {
            try StorageLocation.prepare(for: $0, runningAppID: $0.appID, applicationSupport: support($0.appID)).folder
        }
        XCTAssertEqual(Set(folders).count, 2)
        for folder in folders {
            let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
            XCTAssertEqual(mode, 0o700)
        }
    }

    func testPreparingTwiceKeepsWhatIsThere() throws {
        let id = AppIdentity.budgieDev
        let first = try StorageLocation.prepare(for: id, runningAppID: id.appID, applicationSupport: support(id.appID))
        let file = first.folder.appending(path: "kept")
        try Data("Fake".utf8).write(to: file)
        XCTAssertEqual(try StorageLocation.prepare(for: id, runningAppID: id.appID, applicationSupport: support(id.appID)), first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testRefusesTheOtherAppsID() {
        let pairs: [(AppIdentity, String?)] = [
            (.budgie, AppIdentity.budgieDev.appID), (.budgieDev, AppIdentity.budgie.appID), (.budgieDev, nil),
        ]
        for (identity, running) in pairs {
            assertRefused(.wrongAppID, identity, running, support(identity.appID))
        }
    }

    func testRefusesStorageOutsideItsOwnContainer() {
        let dev = AppIdentity.budgieDev
        assertRefused(.outsideContainer, dev, dev.appID, root.appending(path: "Library/Application Support"))
        assertRefused(.outsideContainer, dev, dev.appID, support(AppIdentity.budgie.appID))
        assertRefused(.outsideContainer, .budgie, AppIdentity.budgie.appID, support(dev.appID))
    }

    private func assertRefused(_ problem: StorageLocation.Problem, _ identity: AppIdentity, _ running: String?, _ url: URL,
                               line: UInt = #line) {
        XCTAssertThrowsError(try StorageLocation.prepare(for: identity, runningAppID: running, applicationSupport: url), line: line) {
            XCTAssertEqual($0 as? StorageLocation.Problem, problem, line: line)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path), "Nothing may be created", line: line)
    }
}
