import XCTest
@testable import DiskKeeperCore

/// A1 (v1.1): browser caches, other apps' logs, Mail attachment copies and the Maven repository.
final class GeneralJunkRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func ago(days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
    private let file = "general-junk.json"

    private func run(_ f: FixtureHome) async throws -> HarnessResult {
        let r = try await RuleHarness.run(bundledFile: file, fixture: f, now: now)
        XCTAssertEqual(r.loadErrors, [])
        let root = f.tmp.url.path
        for i in r.items where !i.path.hasPrefix(root + "/") { XCTFail("item outside the fixture: \(i.path)") }
        return r
    }

    @discardableResult
    private func make(_ f: FixtureHome, _ rel: String, days: Double) throws -> String {
        try f.file(rel + "/payload.bin", bytes: 4096, modified: ago(days: days))
        return try f.dir(rel, modified: ago(days: days))
    }

    // MARK: browsers

    private let chromium: [(name: String, bundle: String, caches: String, support: String)] = [
        ("chrome", "com.google.Chrome", "Library/Caches/Google/Chrome", "Library/Application Support/Google/Chrome"),
        ("edge", "com.microsoft.edgemac", "Library/Caches/Microsoft Edge", "Library/Application Support/Microsoft Edge"),
        ("brave", "com.brave.Browser", "Library/Caches/BraveSoftware/Brave-Browser",
         "Library/Application Support/BraveSoftware/Brave-Browser"),
        ("vivaldi", "com.vivaldi.Vivaldi", "Library/Caches/Vivaldi", "Library/Application Support/Vivaldi"),
    ]

    func testChromiumCachesAreSafeAndNeedTheBrowserQuit() async throws {
        for b in chromium {
            let f = try FixtureHome()
            try make(f, "\(b.caches)/Default/Cache", days: 5)
            try make(f, "\(b.caches)/Profile 1/Cache", days: 0.2)
            try make(f, "\(b.support)/Default/Code Cache", days: 5)
            try make(f, "\(b.support)/Profile 1/GPUCache", days: 5)
            let r = try await run(f)
            let ids = r.items.map(\.ruleID).sorted()
            XCTAssertEqual(ids.count, 4, "\(b.name): \(r.items.map(\.path))")
            for i in r.items {
                XCTAssertEqual(i.requiresAppQuit, b.bundle, "\(b.name) \(i.path)")
                XCTAssertTrue(i.ruleID.hasPrefix("general.browser-\(b.name)-"), i.ruleID)
            }
            XCTAssertEqual(r.tier(f.abs("\(b.caches)/Default/Cache")), .safe)
            XCTAssertEqual(r.tier(f.abs("\(b.caches)/Profile 1/Cache")), .keep, "changed <1 day ago is kept")
            XCTAssertEqual(r.tier(f.abs("\(b.support)/Default/Code Cache")), .safe)
            XCTAssertEqual(r.tier(f.abs("\(b.support)/Profile 1/GPUCache")), .safe)
        }
    }

    func testBrowserProfileDataIsNeverAnItem() async throws {
        for b in chromium {
            let f = try FixtureHome()
            try make(f, "\(b.support)/Default/Code Cache", days: 5)
            // Credentials, cookies, history, extensions and the profile roots themselves
            for name in ["Cookies-journal", "Login Data For Account", "History", "Bookmarks",
                         "Web Data", "Preferences", "Local Storage", "IndexedDB", "Extensions", "Sessions"] {
                try make(f, "\(b.support)/Default/\(name)", days: 400)
                try make(f, "\(b.caches)/Default/\(name)", days: 400)
            }
            try f.file("\(b.support)/Default/Cookies", modified: ago(days: 400))
            try f.file("\(b.support)/Default/Login Data", modified: ago(days: 400))
            try f.file("\(b.support)/Default/Cache", modified: ago(days: 400))   // a file named Cache is not a cache dir
            let r = try await run(f)
            XCTAssertEqual(r.items.map(\.path), [f.abs("\(b.support)/Default/Code Cache")], b.name)
            for i in r.items {
                for bad in ["Cookies", "Login Data", "History", "Bookmarks", "Web Data", "Preferences", "Extensions"] {
                    XCTAssertFalse(i.path.contains(bad), i.path)
                }
            }
            XCTAssertNil(r.item(f.abs(b.support)))
            XCTAssertNil(r.item(f.abs("\(b.support)/Default")))
            XCTAssertNil(r.item(f.abs("\(b.caches)/Default")))
        }
    }

    func testFirefoxCache2Only() async throws {
        let f = try FixtureHome()
        try make(f, "Library/Caches/Firefox/Profiles/abc123.default-release/cache2", days: 5)
        try make(f, "Library/Caches/Firefox/Profiles/abc123.default-release/startupCache", days: 5)
        try make(f, "Library/Application Support/Firefox/Profiles/abc123.default-release/cache2", days: 5)
        try f.file("Library/Application Support/Firefox/Profiles/abc123.default-release/cookies.sqlite", modified: ago(days: 400))
        try f.file("Library/Application Support/Firefox/Profiles/abc123.default-release/logins.json", modified: ago(days: 400))
        try f.file("Library/Application Support/Firefox/Profiles/abc123.default-release/key4.db", modified: ago(days: 400))
        let r = try await run(f)
        XCTAssertEqual(r.items.map(\.path), [f.abs("Library/Caches/Firefox/Profiles/abc123.default-release/cache2")])
        XCTAssertEqual(r.items.first?.tier, .safe)
        XCTAssertEqual(r.items.first?.requiresAppQuit, "org.mozilla.firefox")
    }

    func testSafariIsNotCovered() async throws {
        let f = try FixtureHome()
        try make(f, "Library/Caches/com.apple.Safari/Default/Cache", days: 40)
        try make(f, "Library/Safari/LocalStorage", days: 40)
        try make(f, "Library/Containers/com.apple.Safari/Data/Library/Caches/Cache", days: 40)
        let r = try await run(f)
        XCTAssertTrue(r.items.isEmpty, "\(r.items.map(\.path))")
    }

    func testCookieStoresAreProtectedEvenIfARuleAskedForThem() async throws {
        // Defence in depth: the global guard denies these paths for every rule, scan and cleanup alike.
        let f = try FixtureHome()
        let g = try ScanGuard(environment: f.env, protectPatterns: [])
        for rel in ["Library/Application Support/Google/Chrome/Default/Cookies",
                    "Library/Application Support/Google/Chrome/Default/Login Data",
                    "Library/Application Support/Microsoft Edge/Profile 1/Cookies",
                    "Library/Application Support/BraveSoftware/Brave-Browser/Default/Login Data",
                    "Library/Application Support/Firefox/Profiles/x.default/cookies.sqlite",
                    "Library/Application Support/Firefox/Profiles/x.default/logins.json",
                    "Library/Cookies", ".m2/settings.xml"] {
            XCTAssertFalse(g.check(f.abs(rel)).isAllowed, rel)
        }
    }

    func testAbsentBrowsersAreQuiet() async throws {
        let r = try await run(try FixtureHome())
        XCTAssertTrue(r.items.isEmpty)
        XCTAssertTrue(r.warnings.isEmpty)
    }

    // MARK: app logs

    func testAppLogsSafeOnlyAfterSevenDays() async throws {
        let f = try FixtureHome()
        try make(f, "Library/Logs/Zoom", days: 30)
        try make(f, "Library/Logs/Fresh App", days: 3)
        try f.file("Library/Logs/old.log", modified: ago(days: 20))
        try f.file("Library/Logs/new.log", modified: ago(days: 0.1))
        try make(f, "Library/Logs/Homebrew", days: 90)
        let r = try await run(f)
        XCTAssertEqual(r.tier(f.abs("Library/Logs/Zoom")), .safe)
        XCTAssertEqual(r.tier(f.abs("Library/Logs/Homebrew")), .safe)
        XCTAssertEqual(r.tier(f.abs("Library/Logs/old.log")), .safe)
        XCTAssertEqual(r.tier(f.abs("Library/Logs/Fresh App")), .keep)
        XCTAssertEqual(r.tier(f.abs("Library/Logs/new.log")), .keep)
        XCTAssertEqual(r.items.count, 5)
    }

    func testAppLogsSkipAppleCrashReportsAndAIToolLogs() async throws {
        let f = try FixtureHome()
        for n in ["DiagnosticReports", "CrashReporter", "com.apple.xpc.launchd", "Apple Pay", "AppleSetupAssistant",
                  "Assistant", "Baseband", "PhotosSearch.aapbz", "PhotosUpgrade.aapbz", "PrivacyPreservingMeasurement",
                  "SiriTTSService", "MobileDevice",
                  "Claude", "Cursor", "Windsurf", "Kiro", "kirocrew-desktop", "Antigravity", "orca",
                  "Codex", "AIDiskKeeper", "DiskKeeper"] {
            try make(f, "Library/Logs/\(n)", days: 90)
        }
        try f.file("Library/Logs/fsck_hfs.log", modified: ago(days: 90))
        try f.file("Library/Logs/fsck_apfs.log", modified: ago(days: 90))
        try make(f, "Library/Logs/Zoom", days: 90)
        try make(f, "Library/Logs/Cloudflare WARP", days: 90)
        let r = try await run(f)
        XCTAssertEqual(r.items.map(\.path).sorted(), [f.abs("Library/Logs/Cloudflare WARP"), f.abs("Library/Logs/Zoom")])
        XCTAssertFalse(r.items.contains { $0.path.contains("aapbz") || $0.path.contains("fsck_") })
    }

    func testEveryAIToolLogsRuleIsExcludedFromGenericLogs() throws {
        let dir = try XCTUnwrap(CoreResources.rulesDirectoryURL)
        let junk = try JSONDecoder().decode(RuleFile.self, from: Data(contentsOf: dir.appendingPathComponent("system-junk.json")))
        let general = try JSONDecoder().decode(RuleFile.self, from: Data(contentsOf: dir.appendingPathComponent(file)))
        let logs = try XCTUnwrap(general.rules.first { $0.id == "general.app-logs" })
        var checked = 0
        for r in junk.rules {
            for p in r.paths where p.raw.hasPrefix("$LOGS/") {
                let name = String(p.raw.dropFirst("$LOGS/".count))
                guard !name.contains("/") else { continue }
                XCTAssertTrue(logs.match.exclude.contains { $0.matchesEither(name) }, "\(r.id): \(name) is not excluded")
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 8)
    }

    // MARK: Mail downloads

    func testMailDownloadsReviewAndKeepRecent() async throws {
        let f = try FixtureHome()
        let base = "Library/Containers/com.apple.mail/Data/Library/Mail Downloads"
        try make(f, "\(base)/AAAA-1111", days: 90)
        try make(f, "\(base)/BBBB-2222", days: 10)
        try f.file("\(base)/loose.pdf", modified: ago(days: 90))
        // the mailboxes themselves stay out of reach
        try make(f, "Library/Mail/V10/INBOX.mbox", days: 400)
        try make(f, "Library/Containers/com.apple.mail/Data/Library/Mail/V10", days: 400)
        let r = try await run(f)
        XCTAssertEqual(r.tier(f.abs("\(base)/AAAA-1111")), .review)
        XCTAssertEqual(r.tier(f.abs("\(base)/loose.pdf")), .review)
        XCTAssertEqual(r.tier(f.abs("\(base)/BBBB-2222")), .keep)
        XCTAssertEqual(r.items.count, 3)
        XCTAssertFalse(r.items.contains { $0.tier == .safe })
        XCTAssertTrue(r.items.allSatisfy { $0.requiresAppQuit == "com.apple.mail" })
    }

    // MARK: Maven

    func testMavenRepositoryIsReviewAndSettingsStayOut() async throws {
        let f = try FixtureHome()
        try make(f, ".m2/repository", days: 90)
        try f.file(".m2/settings.xml", modified: ago(days: 90))
        try f.file(".m2/settings-security.xml", modified: ago(days: 90))
        let r = try await run(f)
        XCTAssertEqual(r.items.map(\.path), [f.abs(".m2/repository")])
        XCTAssertEqual(r.items.first?.tier, .review)
        let fresh = try FixtureHome()
        try make(fresh, ".m2/repository", days: 0.2)
        let freshRun = try await run(fresh)
        XCTAssertEqual(freshRun.items.first?.tier, .keep)
    }

    // MARK: consistency

    func testNoRuleIsSafeWithoutAFreshnessOrAgeGuardAndBrowsersNeedQuit() throws {
        let dir = try XCTUnwrap(CoreResources.rulesDirectoryURL)
        let general = try JSONDecoder().decode(RuleFile.self, from: Data(contentsOf: dir.appendingPathComponent(file)))
        XCTAssertEqual(general.rules.count, 16)
        for r in general.rules {
            XCTAssertEqual(r.category, .systemJunk, r.id)
            XCTAssertNotNil(r.localized["vi"]?.title, r.id)
            XCTAssertNotNil(r.localized["vi"]?.explanation, r.id)
            if r.id.hasPrefix("general.browser-") {
                XCTAssertEqual(r.tier, .safe, r.id)
                XCTAssertNotNil(r.cleanup.requiresAppQuit, r.id)
                XCTAssertEqual(r.match.depth, 2, r.id)
                XCTAssertTrue(r.tierWhen.contains { $0.tier == .keep }, "\(r.id) must keep items changed in the last day")
                let g = r.match.glob?.pattern ?? "*"
                XCTAssertFalse(g.contains(where: { "*?[".contains($0) }) && g != "*", "\(r.id): glob must be an exact name")
                XCTAssertTrue(["Cache", "Code Cache", "GPUCache", "cache2"].contains(g), "\(r.id): \(g)")
            }
            XCTAssertEqual(r.cleanup.method, .trash, r.id)
        }
    }

    func testLoadsCleanlyWithAllOtherBundledRules() throws {
        let f = try FixtureHome()
        let result = RuleHarness.loadAllBundled(fixture: f)
        XCTAssertEqual(result.errors, [])
        let ids = result.allRules.map(\.rule.id)
        XCTAssertEqual(ids.count, Set(ids).count, "rule ids must be unique")
        XCTAssertTrue(ids.contains("general.app-logs"))
    }

    func testToolHasADisplayName() {
        XCTAssertEqual(ToolID(rawValue: "general").knownDisplayName, "General cleanup")
    }
}
