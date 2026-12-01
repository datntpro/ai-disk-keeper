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
}

/// An existing path that can't be read is "unreadable" (callers fail closed), never silently defaults.
final class SettingsStoreUnreadableTests: XCTestCase {
    private func assertUnreadable(_ r: (AppSettings, ScanWarning?), _ msg: String, line: UInt = #line) {
        guard case .settingsUnreadable? = r.1?.code else { return XCTFail("\(msg): \(String(describing: r.1))", line: line) }
    }

    func testMissingFileIsDefaultsWithoutWarning() throws {
        let tmp = try TemporaryDirectory()
        let r = SettingsStore(fileURL: tmp.url.appendingPathComponent("s.json")).load()
        XCTAssertNil(r.1)
    }

    func testChmod000FileIsUnreadable() throws {
        let tmp = try TemporaryDirectory()
        let f = try tmp.file("s.json", contents: Data("{}".utf8))
        XCTAssertEqual(chmod(f.path, 0o000), 0)
        defer { _ = chmod(f.path, 0o600) }
        if getuid() == 0 { throw XCTSkip("root reads anything") }
        assertUnreadable(SettingsStore(fileURL: f).load(), "chmod 000")
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.path), "an unreadable file is not moved aside")
    }

    func testDirectoryAtThePathIsUnreadable() throws {
        let tmp = try TemporaryDirectory()
        let d = try tmp.dir("s.json")
        assertUnreadable(SettingsStore(fileURL: d).load(), "directory")
    }

    func testFileVanishingBetweenCheckAndReadIsUnreadable() throws {
        let tmp = try TemporaryDirectory()
        let f = try tmp.file("s.json", contents: Data("{}".utf8))
        let store = SettingsStore(fileURL: f, readData: { _ in throw CocoaError(.fileReadNoSuchFile) })
        assertUnreadable(store.load(), "vanished")
    }
}
