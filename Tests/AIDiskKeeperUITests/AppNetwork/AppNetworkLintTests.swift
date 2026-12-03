import XCTest

/// Per-app network use stays on-device and in memory: nothing is logged or stored, and the only program these sources
/// name is `nettop`, started through the tool-command runner.
final class AppNetworkLintTests: XCTestCase {
    private let banned = [
        "print(", "os_log", "Logger", "NSLog", "UserDefaults", "FileHandle", "write(to", "URLSession",
        "Process(", "ProcessRunner(", "NSTask", "posix_spawn", "dlopen", "dlsym", "/usr/sbin/",
    ]

    func testSourcesLogNothingAndLaunchOnlyNettop() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var checked = 0
        for dir in ["Sources/DiskKeeperCore/AppNetwork", "Sources/AIDiskKeeperUI/AppNetwork"] {
            let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(dir), includingPropertiesForKeys: nil)
            for file in files where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                for word in banned where text.contains(word) { XCTFail("\(file.lastPathComponent) contains \(word)") }
                XCTAssertEqual(text.components(separatedBy: "/usr/bin/").count,
                               text.components(separatedBy: "/usr/bin/nettop").count, file.lastPathComponent)
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 7)
    }
}
