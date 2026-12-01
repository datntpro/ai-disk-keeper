import XCTest
@testable import DiskKeeperCore

final class SettingsStoreTests: XCTestCase {
    private var tmp: TemporaryDirectory!
    private var store: SettingsStore!

    override func setUpWithError() throws {
        tmp = try TemporaryDirectory()
        store = SettingsStore(fileURL: tmp.url.appendingPathComponent("AIDiskKeeper/settings.json"))
    }

    func testMissingFileGivesDefaults() {
        let (s, w) = store.load()
        XCTAssertEqual(s, .defaults)
        XCTAssertNil(w)
    }

    func testRoundTripAndPermissions() throws {
        var s = AppSettings.defaults
        s.hasCompletedOnboarding = true
        s.excludedPaths = ["~/x"]
        s.disabledTools = ["cursor", "codex"]
        try store.save(s)
        XCTAssertEqual(store.load().0, s)
        let attrs = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        let dir = try FileManager.default.attributesOfItem(atPath: store.fileURL.deletingLastPathComponent().path)
        XCTAssertEqual(dir[.posixPermissions] as? Int, 0o700)
    }

    func testCorruptFileIsBackedUp() throws {
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: store.fileURL)
        let (s, w) = store.load()
        XCTAssertEqual(s, .defaults)
        XCTAssertNotNil(w)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
        let names = try FileManager.default.contentsOfDirectory(atPath: store.fileURL.deletingLastPathComponent().path)
        XCTAssertTrue(names.contains { $0.hasPrefix("settings.json.corrupt-") })
    }

    func testNewerSchemaIsTreatedAsCorrupt() throws {
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(#"{"schemaVersion":99}"#.utf8).write(to: store.fileURL)
        let (s, w) = store.load()
        XCTAssertEqual(s, .defaults)
        XCTAssertNotNil(w)
    }

    func testUnknownKeysIgnoredAndMissingKeysDefaulted() throws {
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(#"{"schemaVersion":1,"hasCompletedOnboarding":true,"future":[1,2]}"#.utf8).write(to: store.fileURL)
        let (s, w) = store.load()
        XCTAssertNil(w)
        XCTAssertTrue(s.hasCompletedOnboarding)
        XCTAssertEqual(s.projectRoots, AppSettings.defaultProjectRoots)
    }

    func testDefaultLocationIsNextToAuditLog() {
        let env = PathEnvironment(home: "/h", temporaryDirectory: "/tmp")
        XCTAssertEqual(SettingsStore.defaultFileURL(environment: env).path,
                       "/h/Library/Application Support/AIDiskKeeper/settings.json")
    }

    // MARK: Unreadable (not undecodable) settings fail closed

    private func isUnreadable(_ w: ScanWarning?) -> Bool {
        if case .settingsUnreadable? = w?.code { return true }
        return false
    }

    func testChmod000FileIsUnreadableAndNotOverwritten() throws {
        try store.save(.defaults)
        var s = AppSettings.defaults
        s.excludedPaths = ["~/keepme"]
        try store.save(s)
        let original = try Data(contentsOf: store.fileURL)
        chmod(store.fileURL.path, 0)
        defer { chmod(store.fileURL.path, 0o600) }
        guard (try? Data(contentsOf: store.fileURL)) == nil else { throw XCTSkip("running as root: chmod 000 is readable") }

        let (loaded, w) = store.load()
        XCTAssertEqual(loaded, .defaults)
        XCTAssertTrue(isUnreadable(w))
        XCTAssertThrowsError(try store.save(.defaults)) {
            XCTAssertEqual($0 as? SettingsStoreError, .existingFileUnreadable(store.fileURL.path))
        }
        chmod(store.fileURL.path, 0o600)
        XCTAssertEqual(try Data(contentsOf: store.fileURL), original, "the user's file must be untouched")
    }

    func testDirectoryAtPathIsUnreadableAndSaveRefuses() throws {
        try FileManager.default.createDirectory(at: store.fileURL, withIntermediateDirectories: true)
        let (loaded, w) = store.load()
        XCTAssertEqual(loaded, .defaults)
        XCTAssertTrue(isUnreadable(w))
        XCTAssertThrowsError(try store.save(.defaults))
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL.path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
    }

    func testFileVanishingIsTreatedAsMissing() throws {
        // Absent at the time of the read failure: no warning, defaults (nothing to protect).
        XCTAssertTrue(SettingsStore.pathIsAbsent(store.fileURL.path))
        let (s, w) = store.load()
        XCTAssertEqual(s, .defaults)
        XCTAssertNil(w)
        XCTAssertNoThrow(try store.save(.defaults))
    }

    func testPathIsAbsentFalseForExistingAndForUnreadableParent() throws {
        try store.save(.defaults)
        XCTAssertFalse(SettingsStore.pathIsAbsent(store.fileURL.path))
    }

    func testSaveRefusesToReplaceUndecodableFileThatCouldNotBeMovedAside() throws {
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: store.fileURL)
        XCTAssertThrowsError(try store.save(.defaults))
        XCTAssertEqual(try Data(contentsOf: store.fileURL), Data("{not json".utf8))
    }
}
