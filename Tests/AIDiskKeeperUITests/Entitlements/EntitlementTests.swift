import XCTest
@testable import AIDiskKeeperUI

/// XCTest on purpose: this CI does not run Swift Testing suites, so a lint written with `@Test` could never fail.
@MainActor
final class EntitlementTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func testThirteenProFeatures() { XCTAssertEqual(ProFeature.allCases.count, 13) }

    func testPublicBetaEnablesEveryProFeature() {
        let p = PublicBetaEntitlements()
        for f in ProFeature.allCases {
            XCTAssertEqual(p.access(f), .proFreeDuringBeta)
            XCTAssertTrue(Entitlements.isUsable(f))
        }
    }

    func testProviderIsTheSingleSeam() {
        struct LockAll: EntitlementProvider { func access(_ f: ProFeature) -> FeatureAccess { .locked } }
        let saved = Entitlements.provider
        defer { Entitlements.provider = saved }
        Entitlements.provider = LockAll()
        XCTAssertFalse(Entitlements.isUsable(.dockerCleanup))
    }

    func testProCopyHasDistinctVietnamese() throws {
        let url = Self.root.appendingPathComponent("Sources/AIDiskKeeperUI/Resources/Localizable.xcstrings")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: [String: Any]])
        for key in ["pro.badge.full", "pro.badge.help", "pro.settings.title", "pro.settings.note"] {
            let locs = try XCTUnwrap(strings[key]?["localizations"] as? [String: [String: Any]], key)
            func value(_ l: String) -> String? { (locs[l]?["stringUnit"] as? [String: Any])?["value"] as? String }
            let en = try XCTUnwrap(value("en"), key), vi = try XCTUnwrap(value("vi"), key)
            XCTAssertFalse(vi.isEmpty, key)
            XCTAssertNotEqual(en, vi, key)
        }
    }

    private func swiftFiles(_ dirs: [String]) -> [URL] {
        var out: [URL] = []
        for d in dirs {
            let base = Self.root.appendingPathComponent(d)
            guard let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in e where url.pathExtension == "swift" { out.append(url) }
        }
        return out
    }

    /// Safety is never gated: no entitlement check in Core, the CLIs, the cleanup flow/coordinator, or any model
    /// that deletes. The only allowed Pro reference in those places is the display-only badge in the review sheet.
    func testNoEntitlementChecksInDeletionSafetyCode() throws {
        let ui = "Sources/AIDiskKeeperUI"
        var files = swiftFiles(["Sources/DiskKeeperCore", "Sources/adk", "Sources/adk-scan", "\(ui)/Cleanup"])
        files += swiftFiles([ui]).filter {
            $0.lastPathComponent == "CleanupCoordinator.swift" || $0.lastPathComponent.hasSuffix("Model.swift")
        }
        XCTAssertGreaterThan(files.count, 100, "lint found too few files; path resolution broke")
        XCTAssertTrue(files.contains { $0.lastPathComponent == "CleanupCoordinator.swift" })
        XCTAssertTrue(files.contains { $0.lastPathComponent == "LargeOldModel.swift" })
        let forbidden = ["Entitlements.", "EntitlementProvider", "FeatureAccess", "isUsable("]
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            let name = url.lastPathComponent
            for word in forbidden { XCTAssertFalse(text.contains(word), "\(name) must not use \(word)") }
            if name != "CleanupReviewSheet.swift" {
                XCTAssertFalse(text.contains("ProFeature") || text.contains("ProBadge"), "\(name) must not reference Pro")
            }
        }
    }

    /// v1 has no license code: no unlock flags, keys, tokens, keychain or network inside the entitlement seam.
    func testNoLicenseCode() throws {
        let banned = ["ADK_DEV" + "_UNLOCK", "license" + "Key", "activation" + "Token", "Sec" + "Item", "URL" + "Session"]
        let files = swiftFiles(["Sources/AIDiskKeeperUI/Entitlements"])
        XCTAssertEqual(files.count, 4)
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            for b in banned { XCTAssertFalse(text.contains(b), "\(url.lastPathComponent) must not contain \(b)") }
        }
        for url in swiftFiles(["Sources", "Tests"]) where url.lastPathComponent != "EntitlementTests.swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(text.contains(banned[0]), "\(url.lastPathComponent) must not contain \(banned[0])")
        }
    }
}
