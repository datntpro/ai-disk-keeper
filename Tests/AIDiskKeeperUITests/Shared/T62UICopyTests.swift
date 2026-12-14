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

    func testDockedInspectorColumnFits() {
        // The measured split width of a docked window is 1368 pt: sidebar + detail + inspector must fit in it, and the
        // docked mode begins above it, so the column is never clipped.
        let split = WindowLayout.measuredDockedSplitWidth
        let detail = split - WindowLayout.sidebarIdealWidth - WindowLayout.inspectorIdealWidth - 2
        XCTAssertGreaterThanOrEqual(detail, WindowLayout.detailMinWidth)
        let docked = WindowLayout.dockedInspectorMinWidth
        XCTAssertGreaterThanOrEqual(docked - WindowLayout.sidebarMaxWidth - WindowLayout.inspectorMaxWidth - 2, WindowLayout.detailMinWidth)
        let p = WindowPanes()
        p.windowResized(to: split)
        XCTAssertTrue(p.isNarrow, "1368 pt uses the overlay")
        p.windowResized(to: docked)
        XCTAssertTrue(p.dockedInspectorShown)
    }

    func testOverlayClearanceFollowsTheMeasuredHeader() {
        let p = WindowPanes()
        XCTAssertEqual(p.overlayClearance, 0)
        p.setClearance(88)
        XCTAssertEqual(p.overlayClearance, 88)
        p.setClearance(0)
        XCTAssertEqual(p.overlayClearance, 0)
    }

    func testInspectorShowsTheRowReclickedInASecondList() {
        let a = SidebarSelection.tool(.codex), b = SidebarSelection.category(.aiToolData)
        var pick = InspectorPick()
        pick.pick("x", in: a)
        XCTAssertEqual(pick.shown(in: a), "x")
        XCTAssertNil(pick.shown(in: b), "another list does not show it")
        pick.navigated(to: b)
        XCTAssertNil(pick.id, "arriving drops the pick, so nothing is highlighted and the first click is a real change")
        pick.pick("x", in: b)
        XCTAssertEqual(pick.shown(in: b), "x")
        // Re-picking the same ID in the same list stays shown; picking it again after moving records the new list.
        pick.pick("x", in: a)
        XCTAssertEqual(pick.shown(in: a), "x")
        pick.navigated(to: a)
        XCTAssertEqual(pick.shown(in: a), "x", "navigating to the list it was picked in keeps it")
        pick.clear()
        XCTAssertNil(pick.shown(in: a))
    }

    func testBiggestWinsUsesTheVietnameseRuleText() throws {
        let json = """
        {"schemaVersion":1,"tool":{"id":"t","name":"T"},"rules":[{"id":"t.r","title":"Base","category":"aiToolData",
        "paths":["~/.t/cache"],"match":{"kind":"children"},"tier":"safe","explanation":"English reason. More.",
        "localized":{"vi":{"title":"Tiêu đề","explanation":"Lý do tiếng Việt. Thêm."}}}]}
        """
        let f = try JSONDecoder().decode(RuleFile.self, from: Data(json.utf8))
        let idx = RuleTextIndex(rules: [ResolvedRule(rule: f.rules[0], tool: ToolID(rawValue: "t"), expandedPaths: [], unavailablePaths: [])])
        let item = ItemFixtures.item("folder", ruleID: "t.r")
        XCTAssertEqual(L10n.withLanguage(.vi) { BiggestWins.why(item, idx: idx) }, "Lý do tiếng Việt.")
        XCTAssertEqual(L10n.withLanguage(.en) { BiggestWins.why(item, idx: idx) }, "English reason.")
    }

    func testAppBundleExplanationsAreTranslated() {
        let english = "Moves to the Trash; its leftover files can be reviewed too."
        let item = ScanItem(url: URL(fileURLWithPath: "/Applications/X.app"), displayName: "X", tool: .apps, category: .application,
                            sizeAllocated: 1, sizeLogical: 1, fileCount: 1, lastModified: nil, tier: .review,
                            explanation: english, ruleID: "apps.bundle", cleanupMethod: .trash)
        let en = L10n.withLanguage(.en) { item.uiExplanation() }
        let vi = L10n.withLanguage(.vi) { item.uiExplanation() }
        XCTAssertEqual(en, english)
        XCTAssertNotEqual(vi, english)
        let unknown = ScanItem(url: URL(fileURLWithPath: "/Applications/Y.app"), displayName: "Y", tool: .apps, category: .application,
                               sizeAllocated: 1, sizeLogical: 1, fileCount: 1, lastModified: nil, tier: .review,
                               explanation: "Something new.", ruleID: "apps.bundle", cleanupMethod: .trash)
        XCTAssertEqual(L10n.withLanguage(.vi) { unknown.uiExplanation() }, "Something new.", "an unknown Core text stays English")
    }

    func testAllSkippedIsNotASuccess() {
        func result(_ o: CleanupOutcome) -> CleanupItemResult {
            CleanupItemResult(itemID: "i", path: "/p", bytes: 1, action: .trash, outcome: o, finishedAt: Date())
        }
        func report(_ rs: [CleanupItemResult]) -> CleanupReport {
            CleanupReport(planID: UUID(), startedAt: Date(), finishedAt: Date(), results: rs, wasCancelled: false, auditFailure: nil)
        }
        XCTAssertTrue(CleanupResultView.allSkipped(report([result(.skipped([.missing])), result(.skipped([.duplicate]))])))
        XCTAssertFalse(CleanupResultView.allSkipped(report([result(.skipped([.missing])), result(.trashed(trashPath: nil))])))
        XCTAssertFalse(CleanupResultView.allSkipped(report([])))
        XCTAssertNotEqual(L10n.withLanguage(.en) { CleanupCopy.resultNothingCleaned }, L10n.withLanguage(.en) { CleanupCopy.resultComplete })
    }

    func testDiskActivityIsCollectingUntilTheSecondSample() async {
        let sampler = HostLoadSampler(table: NoTable(), disk: NoDiskStats(), attribution: WorktreeAttribution(home: "/nonexistent"),
                                      freeSpace: { nil }, memoryPressure: { .normal })
        let model = DiskActivityModel(sampler: sampler)
        XCTAssertTrue(model.isCollecting, "no snapshot yet: loading, not \"unavailable\"")
        await model.tick()
        XCTAssertNotNil(model.snapshot)
        XCTAssertTrue(model.isCollecting, "the first sample has no rates: still collecting")
        await model.tick()
        XCTAssertFalse(model.isCollecting, "after the second sample a missing disk reading really is unavailable")
    }
}

private struct NoTable: ProcessTableReading { func snapshot() -> ProcessTableSnapshot? { nil } }
private struct NoDiskStats: DiskStatisticsReading { func read() -> DiskStatistics? { nil } }
