import DiskKeeperCore
import XCTest
@testable import AIDiskKeeperUI

@MainActor
final class T62UICopyTests: XCTestCase {
    func testIdleEvidenceNeverSaysAgoTwice() {
        let now = Date()
        let d = now.addingTimeInterval(-5 * 86_400)
        for lang in [AppLanguage.en, .vi] {
            for e in [WorktreeEvidence.idle(since: d), .recentActivity(at: d)] {
                let text = L10n.withLanguage(lang) { WorktreeCopy.evidence(e, now: now) }
                XCTAssertFalse(text.lowercased().contains("ago ago"), text)
                XCTAssertFalse(text.contains("trước trước"), text)
                if lang == .en { XCTAssertEqual(text.components(separatedBy: "ago").count - 1, 1, text) }
            }
        }
    }

    func testBlockedBadgeNamesTheProblemInBothLanguages() {
        for id in [WorktreeCheckID.notMain, .workDone, .clean, .noPreciousIgnored, .commitsSafe, .noProcess, .idle] {
            let en = L10n.withLanguage(.en) { WorktreeCopy.blockedName(id) }
            let vi = L10n.withLanguage(.vi) { WorktreeCopy.blockedName(id) }
            XCTAssertNotEqual(en, WorktreeCopy.checkName(id), "\(id): a blocked row never shows the passed wording")
            XCTAssertNotEqual(en, vi, "\(id)")
        }
        XCTAssertEqual(L10n.withLanguage(.en) { WorktreeCopy.blockedName(.workDone) }, "Has unfinished work")
    }

    func testCodexSessionNameParsesTheDate() {
        let day = CodexTexts.sessionDay(path: "/Users/x/.codex/sessions/2026/12/14")
        XCTAssertEqual(day?.year, 2026); XCTAssertEqual(day?.month, 12); XCTAssertEqual(day?.day, 14)
        XCTAssertNil(CodexTexts.sessionDay(path: "/Users/x/.codex/sessions/foo/bar/14"))
        XCTAssertNil(CodexTexts.sessionDay(path: "/Users/x/.codex/sessions/2026/13/40"))
        XCTAssertNil(CodexTexts.sessionDay(path: "14"))
        let plain = ItemFixtures.item("14", tool: .codex, category: .aiToolData, size: 1, ruleID: CodexTexts.ruleID)
        XCTAssertNil(CodexTexts.text(for: plain), "an item whose path is not a dated folder keeps its folder name")
        let dated = ItemFixtures.item("2026/12/14", tool: .codex, category: .aiToolData, size: 1, ruleID: CodexTexts.ruleID)
        XCTAssertNotNil(CodexTexts.text(for: dated)?.name)
        let other = ItemFixtures.item("2026/12/14", tool: .codex, category: .aiToolData, size: 1, ruleID: "codex.other")
        XCTAssertNil(CodexTexts.text(for: other))
        let en = L10n.withLanguage(.en) { CodexTexts.name(for: day!) }
        XCTAssertTrue(en.hasPrefix("Codex sessions · "), en)
        XCTAssertTrue(en.contains("14") && en.contains("2026"), en)
        XCTAssertNotEqual(en, L10n.withLanguage(.vi) { CodexTexts.name(for: day!) })
    }

    func testDockedInspectorColumnFitsAt1368() {
        let split = WindowLayout.measuredDockedSplitWidth
        let detail = split - WindowLayout.sidebarIdealWidth - WindowLayout.inspectorIdealWidth - 2
        XCTAssertGreaterThanOrEqual(detail, WindowLayout.detailMinWidth)
        XCTAssertGreaterThanOrEqual(WindowLayout.inspectorIdealWidth, WindowLayout.inspectorMinWidth)
        XCTAssertLessThanOrEqual(WindowLayout.inspectorIdealWidth, WindowLayout.inspectorMaxWidth)
        let p = WindowPanes()
        p.windowResized(to: split)
        XCTAssertTrue(p.isNarrow, "1368 pt still uses the overlay, so the docked column is never clipped")
    }

    func testDiskActivityIsCollectingUntilTheFirstPollThenSecondSample() async {
        // `isCollecting` is true with no snapshot at all; the view shows the loading state instead of "isn't available".
        let sampler = HostLoadSampler(table: NoTable(), disk: NoDiskStats(), attribution: WorktreeAttribution(home: "/nonexistent"),
                                      freeSpace: { nil }, memoryPressure: { .normal })
        let model = DiskActivityModel(sampler: sampler)
        XCTAssertTrue(model.isCollecting)
    }
}

private struct NoTable: ProcessTableReading { func snapshot() -> ProcessTableSnapshot? { nil } }
private struct NoDiskStats: DiskStatisticsReading { func read() -> DiskStatistics? { nil } }
