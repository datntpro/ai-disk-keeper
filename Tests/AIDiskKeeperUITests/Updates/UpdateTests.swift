import Foundation
import XCTest
@testable import AIDiskKeeperUI

private let goodKey = Data(repeating: 7, count: 32).base64EncodedString()

final class UpdateConfigurationTests: XCTestCase {
    private func info(_ url: String? = "https://updates.example.com/adk/appcast.xml", key: String? = goodKey) -> [String: Any] {
        var d: [String: Any] = [:]
        if let url { d["SUFeedURL"] = url }
        if let key { d["SUPublicEDKey"] = key }
        return d
    }

    func testAcceptsHTTPSFeedAndEd25519Key() throws {
        let c = try UpdateConfiguration.parse(info()).get()
        XCTAssertEqual(c.feedURL.absoluteString, "https://updates.example.com/adk/appcast.xml")
        XCTAssertEqual(c.publicKey, goodKey)
    }

    func testRejectsHTTPFeed() {
        XCTAssertEqual(UpdateConfiguration.parse(info("http://updates.example.com/appcast.xml")), .failure(.feedNotHTTPS))
        XCTAssertEqual(UpdateConfiguration.parse(info("file:///tmp/appcast.xml")), .failure(.feedNotHTTPS))
        XCTAssertEqual(UpdateConfiguration.parse(info("https://user:pw@updates.example.com/a.xml")), .failure(.feedNotHTTPS))
    }

    func testRejectsMissingFeedOrKey() {
        XCTAssertEqual(UpdateConfiguration.parse(info(nil)), .failure(.missingFeedURL))
        XCTAssertEqual(UpdateConfiguration.parse(info(" ")), .failure(.missingFeedURL))
        XCTAssertEqual(UpdateConfiguration.parse(info(key: nil)), .failure(.missingPublicKey))
        XCTAssertEqual(UpdateConfiguration.parse(nil), .failure(.missingFeedURL))
    }

    func testRejectsMalformedKey() {
        XCTAssertEqual(UpdateConfiguration.parse(info(key: "not base64!")), .failure(.invalidPublicKey))
        XCTAssertEqual(UpdateConfiguration.parse(info(key: Data(repeating: 1, count: 31).base64EncodedString())), .failure(.invalidPublicKey))
        XCTAssertEqual(UpdateConfiguration.parse(info(key: Data(repeating: 1, count: 64).base64EncodedString())), .failure(.invalidPublicKey))
    }

    /// The shipped Info.plist (template) must keep the updater policy the owner decided; a change here is a security change.
    func testShippedInfoPlistPolicy() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Packaging/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        // Feed and key are valid by the same rules the app enforces at launch.
        let config = try UpdateConfiguration.parse(plist).get()
        XCTAssertEqual(config.feedURL.scheme, "https")
        // Ask on the second launch (key absent), check daily, never install automatically, never profile.
        XCTAssertNil(plist["SUEnableAutomaticChecks"])
        XCTAssertEqual(plist["SUScheduledCheckInterval"] as? Int, 86400)
        XCTAssertEqual(plist["SUAutomaticallyUpdate"] as? Bool, false)
        XCTAssertEqual(plist["SUAllowsAutomaticUpdates"] as? Bool, false)
        XCTAssertEqual(plist["SURequireSignedFeed"] as? Bool, true)
        // Sparkle 2.9 treats a signed feed without pre-extraction verification as a fatal start-up error
        // ("SUVerifyUpdateBeforeExtraction needs to also be enabled if SURequireSignedFeed is enabled"): keep them together.
        XCTAssertEqual(plist["SUVerifyUpdateBeforeExtraction"] as? Bool, true)
        XCTAssertEqual(plist["SUEnableSystemProfiling"] as? Bool, false)
        // No escape hatches: no unsigned/insecure updates, no DSA fallback key, no ATS exception.
        for key in ["SUAllowsInsecureUpdates", "SUPublicDSAKey", "SUPublicDSAKeyFile", "NSAppTransportSecurity"] {
            XCTAssertNil(plist[key], key)
        }
    }
}

@MainActor
final class UpdateSettingsModelTests: XCTestCase {
    private final class FakeUpdater: UpdaterControlling {
        var automaticallyChecksForUpdates: Bool
        var canCheckForUpdates = true
        var checks = 0
        init(automatic: Bool) { automaticallyChecksForUpdates = automatic }
        func checkForUpdates() { checks += 1 }
    }

    func testStartsFromTheUpdatersAnswer() {
        XCTAssertFalse(UpdateSettingsModel(controller: FakeUpdater(automatic: false), openFallback: {}).automaticChecks)
        XCTAssertTrue(UpdateSettingsModel(controller: FakeUpdater(automatic: true), openFallback: {}).automaticChecks)
    }

    func testToggleWritesThroughAndWithdrawalSticks() {
        let u = FakeUpdater(automatic: false)
        let m = UpdateSettingsModel(controller: u, openFallback: {})
        m.setAutomaticChecks(true)
        XCTAssertTrue(u.automaticallyChecksForUpdates)
        XCTAssertTrue(m.automaticChecks)
        m.setAutomaticChecks(false)
        XCTAssertFalse(u.automaticallyChecksForUpdates)
        XCTAssertFalse(m.automaticChecks)
    }

    func testRefreshPicksUpAnswerGivenInSparklePrompt() {
        let u = FakeUpdater(automatic: false)
        let m = UpdateSettingsModel(controller: u, openFallback: {})
        u.automaticallyChecksForUpdates = true   // user pressed "Check Automatically" in Sparkle's prompt
        m.refresh()
        XCTAssertTrue(m.automaticChecks)
    }

    func testManualCheckWorksWhenAutomaticIsOff() {
        let u = FakeUpdater(automatic: false)
        var opened = 0
        let m = UpdateSettingsModel(controller: u, openFallback: { opened += 1 })
        m.checkNow()
        XCTAssertEqual(u.checks, 1)
        XCTAssertEqual(opened, 0)
    }

    func testWithoutUpdaterTogglesAreInertAndCheckOpensReleases() {
        var opened = 0
        let m = UpdateSettingsModel(controller: nil, openFallback: { opened += 1 })
        XCTAssertFalse(m.isAvailable)
        m.setAutomaticChecks(true)
        XCTAssertFalse(m.automaticChecks, "no updater means no consent can be recorded")
        m.checkNow()
        XCTAssertEqual(opened, 1)
    }

    func testUnpackagedBuildNeverStartsSparkle() {
        UpdateCenter.start(bundle: Bundle(for: UpdateSettingsModelTests.self))   // an .xctest bundle, not an .app
        XCTAssertFalse(UpdateCenter.shared.isAvailable)
    }
}
