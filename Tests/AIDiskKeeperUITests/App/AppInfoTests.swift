import AppKit
import XCTest
@testable import AIDiskKeeperUI

@MainActor
final class AppInfoTests: XCTestCase {
    func testLinksAreGitHubHTTPS() {
        for u in AppLinks.all {
            XCTAssertEqual(u.scheme, "https")
            XCTAssertEqual(u.host, "github.com")
            XCTAssertTrue(u.path.hasPrefix("/datntpro/ai-disk-keeper"), u.absoluteString)
        }
    }

    func testUpdatesLinkIsReleasesIndexNotLatest() {
        XCTAssertEqual(AppLinks.releases.absoluteString, "https://github.com/datntpro/ai-disk-keeper/releases")
    }

    func testIssueURLHasNoPersonalData() {
        let s = ReportProblem.issueURL(info: ["CFBundleShortVersionString": "9.9.9", "CFBundleVersion": "42"],
                                       osVersion: "Version 99", language: "vi").absoluteString
        let decoded = s.removingPercentEncoding ?? s
        XCTAssertTrue(decoded.contains("9.9.9"))
        XCTAssertTrue(decoded.contains("macOS: Version 99"))
        XCTAssertFalse(decoded.contains(NSHomeDirectory()))
        XCTAssertFalse(decoded.contains(NSUserName()))
        if let host = Host.current().localizedName { XCTAssertFalse(decoded.contains(host)) }
        XCTAssertLessThan(s.utf8.count, 8 * 1024)
    }

    /// The panel appends "(<.version>)" to the application version, so the latter must not carry the build.
    func testAboutOptionsKeepTheBuildOutOfTheApplicationVersion() {
        var info: [String: Any] = ["CFBundleShortVersionString": "1.0.0", "CFBundleVersion": "130"]
        var o = AboutPanel.options(info: info)
        XCTAssertEqual(o[.applicationVersion] as? String, "1.0.0")
        XCTAssertEqual(o[.version] as? String, "130")
        info["ADKReleaseLabel"] = "1.0.0-rc.1"
        o = AboutPanel.options(info: info)
        XCTAssertEqual(o[.applicationVersion] as? String, "1.0.0-rc.1")
        XCTAssertEqual(o[.version] as? String, "130")
    }

    func testCreditsHaveThreeLinksInBothLanguages() {
        for lang in [AppLanguage.en, .vi] {
            L10n.withLanguage(lang) {
                let c = AboutPanel.credits()
                XCTAssertFalse(c.string.isEmpty)
                var n = 0
                c.enumerateAttribute(.link, in: NSRange(location: 0, length: c.length)) { v, _, _ in if v != nil { n += 1 } }
                XCTAssertEqual(n, 3)
            }
        }
    }
}
