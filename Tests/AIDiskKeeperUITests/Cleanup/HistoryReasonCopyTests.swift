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

    /// Codes whose sentence needs a value the log never stored get a neutral line, never the raw code.
    func testValueBearingCodesFallBackToNeutralCopy() {
        for code in ["appRunning", "appStateUnknown", "inUse", "protectedPath", "toolUnavailable", "methodNotSupported"] {
            XCTAssertEqual(CleanupCopy.historyReason(code), CleanupCopy.leftAlone, code)
            XCTAssertNotEqual(CleanupCopy.historyReason(code), code)
        }
    }

    func testUnknownCodeIsNeutral() {
        XCTAssertEqual(CleanupCopy.historyReason("totally-unknown"), CleanupCopy.leftAlone)
        XCTAssertEqual(CleanupCopy.historyReason("appBundleRefused:bogus"), CleanupCopy.leftAlone)
    }
}
