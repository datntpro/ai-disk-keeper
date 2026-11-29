import DiskKeeperCore
import Foundation
import SwiftUI
import XCTest
@testable import AIDiskKeeperUI

@MainActor
final class LogArchiveUITests: XCTestCase {
    func testFlowSwitchesBetweenTrashAndCompressAsSeparatePlans() async {
        let engine = FakeCleanupEngine()
        let flow = CleanupFlowModel(engine: engine)
        let session = ItemFixtures.item("session.jsonl", tool: .claudeCode, size: 100_000, ruleID: "claude-code.transcripts")

        await flow.review([session])
        XCTAssertTrue(flow.supportsCompressChoice)
        XCTAssertEqual(flow.selectedAction, .trash)
        if case .previewing(let p1, _) = flow.state {
            XCTAssertTrue(p1.entries.allSatisfy { $0.action == .trash })
        } else { XCTFail() }

        await flow.switchAction(.compress)
        XCTAssertEqual(flow.selectedAction, .compress)
        if case .previewing(let p2, _) = flow.state {
            XCTAssertTrue(p2.entries.allSatisfy { $0.action == .compress })
        } else { XCTFail() }

        await flow.confirm()
        let executed = await engine.executedPlans
        XCTAssertEqual(executed.count, 1)
        XCTAssertTrue(executed[0].entries.allSatisfy { $0.action == .compress })

        if case .finished(let report, _) = flow.state {
            XCTAssertEqual(CleanupCoordinator.trashedIDs(in: report), [session.id])
        } else { XCTFail() }
    }

    func testHistoryModelRestoreStateAndHandler() async {
        let run = UUID()
        let archive = "/Users/t/Library/Application Support/AIDiskKeeper/Archives/claude-code/s.jsonl.gz"
        let archivedRec = AuditRecord(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            runID: run, itemID: "i", path: "/Users/t/.claude/projects/p/s.jsonl",
            bytes: 4096, action: .compress, result: "archived", trashPath: nil,
            ruleID: "claude-code.transcripts", tool: .claudeCode, reasons: [], error: nil,
            archivePath: archive, sha256: "abc"
        )
        let data = (String(decoding: try! DiskKeeperJSON.makeEncoder().encode(archivedRec), as: UTF8.self) + "\n").data(using: .utf8)!
        let m = HistoryModel(
            logURL: URL(fileURLWithPath: "/nonexistent/audit.jsonl"),
            home: "/Users/t",
            archiveRoot: "/Users/t/Library/Application Support/AIDiskKeeper/Archives",
            exists: { $0 == archive },
            load: { _ in AuditHistoryReader.parse(data) },
            restoreHandler: { rec in
                RestoreResult(restoredPath: rec.path, archivePath: rec.archivePath ?? "", bytes: rec.bytes, sha256: "abc")
            }
        )
        await m.refresh()
        XCTAssertTrue(m.canRestore(archivedRec))
        await m.restore(archivedRec)
        XCTAssertNotNil(m.restoredMessage)
        XCTAssertNil(m.restoreError)
    }

    func testSettingsModelUpdatesArchiveThresholds() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LogArchSettings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let env = PathEnvironment(home: "/Users/t", temporaryDirectory: "/tmp")
        let model = SettingsModel(store: SettingsStore(fileURL: dir.appendingPathComponent("s.json")),
                                  environment: env, probe: { .granted })
        model.setArchiveMinAgeDays(45)
        model.setArchiveKeepNewestPerProject(8)
        XCTAssertEqual(model.archiveSettings.current.minAgeDays, 45)
        XCTAssertEqual(model.archiveSettings.current.keepNewest, 8)
    }

    func testCompressReviewAndResultSheetsRender() {
        let item = ItemFixtures.item("session.jsonl", tool: .claudeCode, size: 10_000_000, ruleID: "claude-code.transcripts")
        let entry = CleanupPlanEntry(item: item, action: .compress, blockers: [], fingerprint: nil, estimatedArchiveBytes: 1_000_000)
        let plan = CleanupPlan(createdAt: Date(), entries: [entry])
        var sheet = CleanupReviewSheet(plan: plan, notice: nil, supportsCompress: true, selectedAction: .compress,
                                       onSelectAction: { _ in }, onRecheck: {}, onCancel: {}, onConfirm: {})
        sheet.scrolls = false
        let r1 = ImageRenderer(content: sheet.frame(width: 680).fixedSize(horizontal: false, vertical: true))
        XCTAssertNotNil(r1.cgImage)

        let report = CleanupReport(planID: plan.id, startedAt: Date(), finishedAt: Date(), results: [
            CleanupItemResult(itemID: item.id, path: item.path, bytes: item.sizeAllocated, action: .compress,
                              outcome: .archived(archivePath: "/tmp/fixture/Archives/s.jsonl.gz"), finishedAt: Date())
        ], wasCancelled: false, auditFailure: nil)
        var res = CleanupResultView(report: report, environment: PathEnvironment(home: "/tmp/fixture", temporaryDirectory: "/tmp"),
                                    plan: plan, onDone: { _ in })
        res.scrolls = false
        let r2 = ImageRenderer(content: res.frame(width: 680).fixedSize(horizontal: false, vertical: true))
        XCTAssertNotNil(r2.cgImage)
    }
}
