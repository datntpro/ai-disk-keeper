import Foundation
import Testing
@testable import AIDiskKeeperUI

@Suite("Entitlements") @MainActor
struct EntitlementTests {
    @Test func thirteenProFeatures() { #expect(ProFeature.allCases.count == 13) }

    @Test func publicBetaEnablesEveryProFeature() {
        let p = PublicBetaEntitlements()
        for f in ProFeature.allCases { #expect(p.access(f) == .proFreeDuringBeta) }
        for f in ProFeature.allCases { #expect(Entitlements.isUsable(f)) }
    }

    @Test func providerIsTheSingleSeam() {
        struct LockAll: EntitlementProvider { func access(_ f: ProFeature) -> FeatureAccess { .locked } }
        let saved = Entitlements.provider
        defer { Entitlements.provider = saved }
        Entitlements.provider = LockAll()
        #expect(!Entitlements.isUsable(.dockerCleanup))
    }

    @Test func copyIsBilingual() {
        #expect(ProCopy.full == "Pro — free during beta" || ProCopy.full == "Pro — miễn phí trong bản beta")
    }

    /// Safety is never gated: no entitlement check in the core library, CLIs, or the cleanup/safety plumbing.
    /// The only allowed use inside Cleanup/ is the display-only badge in the review sheet.
    @Test func noEntitlementChecksInDeletionSafetyCode() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        let forbidden = ["Entitlements.", "EntitlementProvider", "FeatureAccess", "isUsable("]
        var checked = 0
        for dir in ["DiskKeeperCore", "adk", "adk-scan", "AIDiskKeeperUI/Cleanup"] {
            let base = sources.appendingPathComponent(dir)
            guard let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in e where url.pathExtension == "swift" {
                let text = try String(contentsOf: url, encoding: .utf8)
                checked += 1
                for word in forbidden { #expect(!text.contains(word), "\(url.lastPathComponent) must not use \(word)") }
                if !url.lastPathComponent.hasSuffix("CleanupReviewSheet.swift") {
                    #expect(!text.contains("ProFeature") && !text.contains("ProBadge"), "\(url.lastPathComponent) must not reference Pro")
                }
            }
        }
        #expect(checked > 20, "lint found too few files; path resolution broke")
    }
}
