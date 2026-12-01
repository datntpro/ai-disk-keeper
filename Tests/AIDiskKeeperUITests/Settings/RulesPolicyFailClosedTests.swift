import AppKit
import DiskKeeperCore
import SwiftUI
import XCTest
@testable import AIDiskKeeperUI

@MainActor
final class RulesPolicyFailClosedTests: XCTestCase {
    private var dir: URL!
    private var env: PathEnvironment!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("adk-t23f-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        env = PathEnvironment(home: dir.path + "/home", temporaryDirectory: dir.path + "/tmp")
        addTeardownBlock { [dir] in
            _ = chmod(dir!.path, 0o700)
            try? FileManager.default.removeItem(at: dir!)
        }
    }

    private func item() -> ScanItem {
        ScanItem(url: URL(fileURLWithPath: env.home + "/x"), displayName: "x", tool: "t", category: .aiToolData,
                 sizeAllocated: 1, sizeLogical: 1, fileCount: 1, lastModified: nil, tier: .safe,
                 explanation: "x", ruleID: "t.r")
    }

    /// F1 case 1: the save fails (full disk). The Keep still holds in memory and the engine provider sees it.
    func testFailedSaveStillEnforcesTheChange() throws {
        // A read-only folder (no settings.json yet) makes every save fail. (A directory AT the path is now an
        // unreadable-settings case: see testDirectoryAtSettingsPathIsUntrusted.)
        let sub = dir.appendingPathComponent("ro")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let file = sub.appendingPathComponent("AIDiskKeeper/settings.json")
        chmod(sub.path, 0o500)
        addTeardownBlock { _ = chmod(sub.path, 0o700) }
        guard access(sub.path, W_OK) != 0 else { throw XCTSkip("running as root") }
        let m = SettingsModel(store: SettingsStore(fileURL: file), environment: env, probe: { .unknown })
        let it = item()
        m.overrideTier(of: it, to: .keep)
        XCTAssertTrue(m.userPolicySaveFailed)
        XCTAssertEqual(m.userPolicyProvider.policy.effectiveTier(for: it), .keep)
        XCTAssertTrue(m.userPolicyProvider.isTrusted)
        m.ignoreItem(it.id)
        XCTAssertTrue(m.userPolicyProvider.policy.hides(it))
    }

    /// #210: a directory (or any unreadable thing) at the settings path is untrusted, not an empty policy.
    func testDirectoryAtSettingsPathIsUntrusted() throws {
        let file = dir.appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let m = SettingsModel(store: SettingsStore(fileURL: file), environment: env, probe: { .unknown })
        XCTAssertTrue(m.userPolicyUnreadable)
        XCTAssertFalse(m.userPolicyProvider.isTrusted)
        m.overrideTier(of: item(), to: .keep)
        XCTAssertTrue(m.userPolicySaveFailed, "the existing path must not be overwritten")
    }

    /// F1 case 2: settings.json exists but can't be decoded (newer schema). Cleanup is blocked until acknowledged.
    func testUnreadableSettingsAtLaunchIsUntrustedUntilAcknowledged() throws {
        let file = dir.appendingPathComponent("settings.json")
        try Data(#"{"schemaVersion":99,"tierOverrides":{"a":"keep"}}"#.utf8).write(to: file)
        let m = SettingsModel(store: SettingsStore(fileURL: file), environment: env, probe: { .unknown })
        XCTAssertTrue(m.userPolicyUnreadable)
        XCTAssertFalse(m.userPolicyProvider.isTrusted)
        m.acknowledgeUnreadablePolicy()
        XCTAssertTrue(m.userPolicyProvider.isTrusted)
        XCTAssertFalse(m.userPolicyUnreadable)
    }

    func testMissingSettingsFileIsTrusted() {
        let m = SettingsModel(store: SettingsStore(fileURL: dir.appendingPathComponent("none.json")), environment: env, probe: { .unknown })
        XCTAssertTrue(m.userPolicyProvider.isTrusted)
        XCTAssertFalse(m.userPolicyUnreadable)
    }

    func testBlockerHasCopyAndNextStep() {
        XCTAssertEqual(CleanupBlocker.userPolicyUnavailable.code, "userPolicyUnavailable")
        XCTAssertFalse(CleanupCopy.sentence(for: .userPolicyUnavailable).isEmpty)
    }

    /// F2: the Rules tab is backed by a scroll view, so the controls below the file list stay reachable.
    func testRulesTabHasAScrollView() {
        let m = SettingsModel(store: SettingsStore(fileURL: dir.appendingPathComponent("s.json")), environment: env, probe: { .unknown })
        let host = NSHostingView(rootView: RulesSettingsView(model: m).frame(width: 560, height: 420))
        host.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
        host.layoutSubtreeIfNeeded()
        func hasScroll(_ v: NSView) -> Bool { v is NSScrollView || v.subviews.contains(where: hasScroll) }
        XCTAssertTrue(hasScroll(host), "the Rules form must scroll (.formStyle(.grouped))")
    }

    /// F5: hidden large files and duplicates drop out of the reports the modules and Care stages show.
    func testReportsDropHiddenEntries() {
        let f = LargeOldFix.file("Documents/hide.bin", mb: 10)
        let id = ScanItem.makeID(ruleID: "large.other", url: URL(fileURLWithPath: f.path))
        let report = LargeFileReport(files: [f, LargeOldFix.file("Documents/keep.bin", mb: 10)])
        XCTAssertEqual(UserPolicy(ignoredItemIDs: [id]).filtered(report).files.map(\.path), [LargeOldFix.root + "/Documents/keep.bin"])
        XCTAssertTrue(UserPolicy(disabledRuleIDs: ["large.other"]).filtered(report).files.isEmpty)
        XCTAssertEqual(UserPolicy.empty.filtered(report).files.count, 2)
    }

    /// #217 F1: unreadable at launch, user fixes permissions, then changes a setting: their real rules survive.
    func testFixedPermissionsThenChangeKeepsRealRulesAndMergesChange() throws {
        let file = dir.appendingPathComponent("settings.json")
        var real = AppSettings.defaults
        real.excludedPaths = ["~/keepme"]
        real.tierOverrides["t.r:x"] = .keep
        try SettingsStore(fileURL: file).save(real)
        chmod(file.path, 0)
        addTeardownBlock { _ = chmod(file.path, 0o600) }
        guard (try? Data(contentsOf: file)) == nil else { throw XCTSkip("running as root") }

        let m = SettingsModel(store: SettingsStore(fileURL: file), environment: env, probe: { .unknown })
        XCTAssertFalse(m.userPolicyProvider.isTrusted)
        m.setUseScanCache(false)                       // refused while unreadable
        XCTAssertTrue(m.userPolicySaveFailed)
        chmod(file.path, 0o600)                        // user fixes it
        m.setShowMenuBarItem(!m.settings.showMenuBarItem)

        let onDisk = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: file))
        XCTAssertEqual(onDisk.excludedPaths, ["~/keepme"])
        XCTAssertEqual(onDisk.tierOverrides, real.tierOverrides)
        XCTAssertEqual(onDisk.showMenuBarItem, !real.showMenuBarItem)
        XCTAssertTrue(m.userPolicyProvider.isTrusted)
        XCTAssertFalse(m.userPolicyUnreadable)
    }

    func testReloadSettingsAdoptsFixedFileAndStaysClosedWhileUnreadable() throws {
        let file = dir.appendingPathComponent("settings.json")
        var real = AppSettings.defaults
        real.excludedPaths = ["~/keepme"]
        try SettingsStore(fileURL: file).save(real)
        chmod(file.path, 0)
        addTeardownBlock { _ = chmod(file.path, 0o600) }
        guard (try? Data(contentsOf: file)) == nil else { throw XCTSkip("running as root") }
        let m = SettingsModel(store: SettingsStore(fileURL: file), environment: env, probe: { .unknown })
        XCTAssertFalse(m.reloadSettings())
        XCTAssertFalse(m.userPolicyProvider.isTrusted)
        chmod(file.path, 0o600)
        XCTAssertTrue(m.reloadSettings())
        XCTAssertEqual(m.settings.excludedPaths, ["~/keepme"])
        XCTAssertTrue(m.userPolicyProvider.isTrusted)
    }

    /// Same, for a file that was undecodable and could not be moved aside (a directory at the path stands in for it).
    func testUndecodableFixedByHandThenChangeKeepsRealRules() throws {
        let sub = dir.appendingPathComponent("ud")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let file = sub.appendingPathComponent("settings.json")
        try Data("{not json".utf8).write(to: file)
        chmod(sub.path, 0o500)   // can't move it aside
        addTeardownBlock { _ = chmod(sub.path, 0o700) }
        guard access(sub.path, W_OK) != 0 else { throw XCTSkip("running as root") }
        let m = SettingsModel(store: SettingsStore(fileURL: file), environment: env, probe: { .unknown })
        XCTAssertTrue(m.userPolicyUnreadable)
        chmod(sub.path, 0o700)
        var real = AppSettings.defaults
        real.excludedPaths = ["~/handfixed"]
        try DiskKeeperJSON.makeEncoder(pretty: true).encode(real).write(to: file)   // user repairs it by hand
        m.setShowMenuBarItem(!m.settings.showMenuBarItem)
        let onDisk = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: file))
        XCTAssertEqual(onDisk.excludedPaths, ["~/handfixed"])
        XCTAssertEqual(onDisk.showMenuBarItem, !real.showMenuBarItem)
    }

    /// #217 N1: undecodable + moved aside → first save writes defaults → second change must not restore trust.
    func testMovedAsideThenTwoChangesStaysUntrustedUntilAcknowledged() throws {
        let file = dir.appendingPathComponent("settings.json")
        try Data(#"{"schemaVersion":99,"tierOverrides":{"a":"keep"}}"#.utf8).write(to: file)
        let m = SettingsModel(store: SettingsStore(fileURL: file), environment: env, probe: { .unknown })
        XCTAssertTrue(m.userPolicyUnreadable)
        m.setShowMenuBarItem(!m.settings.showMenuBarItem)
        m.setUseScanCache(!m.settings.useScanCache)
        XCTAssertTrue(m.userPolicyUnreadable)
        XCTAssertFalse(m.userPolicyProvider.isTrusted)
        XCTAssertNotNil(m.loadWarning)
        m.acknowledgeUnreadablePolicy()
        XCTAssertTrue(m.userPolicyProvider.isTrusted)
    }
}
