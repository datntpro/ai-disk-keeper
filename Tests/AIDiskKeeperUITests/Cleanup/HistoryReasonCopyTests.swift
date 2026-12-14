import DiskKeeperCore
import XCTest
@testable import AIDiskKeeperUI

/// The Cleanup History stores only an audit reason *code* per skipped item; `CleanupCopy.historyReason` must turn
/// each code back into the user sentence, never show the raw code (#138).
final class HistoryReasonCopyTests: XCTestCase {
    /// Blockers whose `sentence(for:)` ignores their associated value: the stored code must map to that exact sentence.
    private let valueFree: [CleanupBlocker] = [
        .keepTier, .notActionable, .missing, .isSymlink, .notOwnedByUser(uid: 7), .identityChanged,
        .changedSinceScan(ChangeDetail(scannedBytes: 1, currentBytes: 2, scannedModified: nil, currentModified: nil)),
        .nestedInAnotherItem(otherItemID: "x"), .duplicate, .permanentDeleteDisabled,
        .wouldRemoveAllCopies(groupID: "g"), .survivorChanged(groupID: "g"), .duplicateGroupUnknown(groupID: "g"),
        .requiresAdmin(bundleID: "b"), .needsAppManagementPermission(bundleID: "b"),
        .toolCommandUnavailable, .auditIntentNotWritten, .toolCommandNotAllowed(reason: "r"),
        .inUseUnknown, .modifiedRecently, .userPolicyUnavailable, .ignoredByUser, .inUseByTool(detail: "d"),
        .notCompressible, .datalessFile, .insufficientSpaceForArchive, .archiveVerifyFailed,
    ]

    func testValueFreeCodesMapToTheirSentence() {
        for b in valueFree {
            XCTAssertEqual(CleanupCopy.historyReason(b.auditReason), CleanupCopy.sentence(for: b), "code \(b.auditReason)")
            XCTAssertNotEqual(CleanupCopy.historyReason(b.auditReason), b.auditReason, "code \(b.auditReason) still shows raw")
        }
    }

    func testAppBundleRefusalCodesKeepSpecificWording() {
        for r in AppBundleRefusal.allCases {
            let code = CleanupBlocker.appBundleRefused(r).auditReason   // "appBundleRefused:<raw>"
            XCTAssertTrue(code.hasPrefix("appBundleRefused:"), code)
            XCTAssertEqual(CleanupCopy.historyReason(code), CleanupCopy.sentence(for: .appBundleRefused(r)), code)
            XCTAssertNotEqual(CleanupCopy.historyReason(code), code)
        }
    }

    /// Every code the engine can write gets a specific sentence: never the raw code, never the generic `leftAlone`.
    func testEveryAuditCodeHasASpecificMessage() {
        let codes = CleanupBlocker.allAuditCodes
        XCTAssertEqual(Set(codes).count, codes.count, "duplicate audit codes")
        XCTAssertTrue(codes.contains("toolRefused") && codes.contains("appBundleRefused:symlink"))
        for code in codes {
            let text = CleanupCopy.historyReason(code)
            XCTAssertNotEqual(text, CleanupCopy.leftAlone, "code \(code) falls back to leftAlone")
            XCTAssertNotEqual(text, code, "code \(code) shows raw")
            XCTAssertFalse(text.isEmpty, code)
        }
    }

    /// The value-bearing codes use the value-free History sentence, in English and Vietnamese.
    func testValueBearingCodesUseValueFreeSentence() {
        for code in ["appRunning", "appStateUnknown", "inUse", "protectedPath", "toolUnavailable", "methodNotSupported",
                     "symlinkInParentChain", "containsProtectedContent", "worktreeNotSafe", "toolRefused",
                     "tooRecentToArchive", "keptRecentSession", "sizingFailed", "toolNotRunning"] {
            XCTAssertTrue(CleanupCopy.hasValueFreeHistory(code), code)
        }
    }

    func testEveryAuditCodeIsLocalizedInVietnamese() throws {
        let vi = try Self.viCatalog()
        for code in CleanupBlocker.allAuditCodes where CleanupCopy.hasValueFreeHistory(code) {
            XCTAssertNotNil(vi["history.blocker.\(code)"], "no vi string for \(code)")
        }
    }

    private static func viCatalog() throws -> [String: String] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AIDiskKeeperUI/Resources/Localizable.xcstrings")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        var out: [String: String] = [:]
        for (k, v) in strings {
            let loc = (v as? [String: Any])?["localizations"] as? [String: Any]
            let unit = (loc?["vi"] as? [String: Any])?["stringUnit"] as? [String: Any]
            if let s = unit?["value"] as? String { out[k] = s }
        }
        return out
    }

    func testUnknownCodeIsNeutral() {
        XCTAssertEqual(CleanupCopy.historyReason("totally-unknown"), CleanupCopy.leftAlone)
        XCTAssertEqual(CleanupCopy.historyReason("appBundleRefused:bogus"), CleanupCopy.leftAlone)
    }
}
