import Darwin
import Foundation
import XCTest
@testable import DiskKeeperCore

final class WorktreeToolCommandTests: XCTestCase {
    private struct SpyTrash: TrashAdapter {
        final class Box: @unchecked Sendable { var calls: [String] = [] }
        let box = Box()
        func trashItem(at url: URL) throws -> URL? {
            box.calls.append(url.path)
            return nil
        }
    }

    private struct FakeUsageSource: ProcessUsageSource {
        let holds: [ProcessHold]?
        init(_ holds: [ProcessHold]?) { self.holds = holds }
        func snapshot(userID: uid_t) -> [ProcessHold]? { holds }
    }

    private final class MutableProcessTable: ProcessTableReading, @unchecked Sendable {
        private let lock = NSLock()
        private var records: [ProcessRecord]?
        init(_ records: [ProcessRecord]? = []) { self.records = records }
        func set(_ records: [ProcessRecord]?) { lock.lock(); self.records = records; lock.unlock() }
        func snapshot() -> ProcessTableSnapshot? {
            lock.lock(); defer { lock.unlock() }
            return records.map { ProcessTableSnapshot(at: .now, wall: Date(), records: $0) }
        }
    }

    private final class MutableUsageSource: ProcessUsageSource, @unchecked Sendable {
        private let lock = NSLock()
        private var holds: [ProcessHold]?
        init(_ holds: [ProcessHold]? = []) { self.holds = holds }
        func set(_ holds: [ProcessHold]?) { lock.lock(); self.holds = holds; lock.unlock() }
        func snapshot(userID: uid_t) -> [ProcessHold]? {
            lock.lock(); defer { lock.unlock() }
            return holds
        }
    }

    private func env(for s: WorktreeScenario) -> PathEnvironment {
        PathEnvironment(home: s.fx.home, temporaryDirectory: s.fx.tmp.path("scratch"), variables: [:])
    }

    private func makeHarness(
        scenario s: WorktreeScenario,
        processes: any ProcessTableReading = MutableProcessTable([]),
        inUse: (any ProcessUsageSource)? = MutableUsageSource([]),
        orcaPath: String? = nil,
        prSource: any PRStatusSource = DisabledPRStatusSource(),
        runner: (any ToolProcessRunning)? = nil,
        auditURL: URL? = nil,
        trash: SpyTrash = SpyTrash(),
        now: Date = Date().addingTimeInterval(86400 * 30),
        skipRevalidate: Bool = false
    ) throws -> (CleanupEngine, ToolCommandPerformer, URL) {
        let e = env(for: s)
        let logURL = auditURL ?? URL(fileURLWithPath: s.fx.tmp.path("audit/audit.jsonl"))
        let specs = WorktreeToolCommands.makeSpecs(
            gitCandidates: { _ in WorktreeToolCommands.defaultGitCandidates() },
            orcaCandidates: { _ in orcaPath.map { [$0] } ?? [] },
            processes: processes,
            inUse: inUse,
            prSource: prSource,
            settingsProvider: { _ in AppSettings() },
            protectedPathsProvider: { try? ProtectedPaths(homeDirectory: $0.home, temporaryDirectory: $0.temporaryDirectory) },
            ownCWDs: { ["/"] },
            now: { now },
            skipRevalidate: skipRevalidate
        )
        let performer = ToolCommandPerformer(
            registry: ToolCommandRegistry(specs: specs),
            context: ToolCommandContext(environment: e, runner: runner ?? ToolCommandRunner()),
            intentLog: AuditLog(fileURL: logURL)
        )
        let engine = CleanupEngine(
            pathGuard: try s.protectedPaths(),
            auditLog: AuditLog(fileURL: logURL),
            trash: trash,
            runningApps: FakeRunningApps(),
            toolCommands: performer,
            inUse: inUse,
            now: { now }
        )
        return (engine, performer, logURL)
    }

    private func firstSafeItem(in s: WorktreeScenario, orca: OrcaListResult = OrcaListResult(),
                               now: Date = Date().addingTimeInterval(86400 * 30)) async throws -> ScanItem {
        let inv = try s.inventory(orca: orca, now: now)
        let res = await inv.refresh(settings: AppSettings())
        let row = try XCTUnwrap(res.rows.first { $0.verdict.eligible })
        return WorktreeInventory.scanItem(for: row)
    }

    private func writeFakeScript(in fx: TemporaryDirectory, name: String, body: String) throws -> String {
        let url = try fx.file("bin/\(name)", contents: Data("#!/bin/sh\n\(body)\n".utf8))
        chmod(url.path, 0o755)
        chmod(url.deletingLastPathComponent().path, 0o755)
        return url.path
    }

    // MARK: - Tests

    func testBuiltinRuleIDIsRefused() async throws {
        let s = try WorktreeScenario()
        let w = try s.ffMerged()
        let item = ScanItem(
            url: w, displayName: "ff", tool: .git, category: .worktree,
            project: ProjectRef(rootURL: s.repo),
            sizeAllocated: 1, sizeLogical: 1, fileCount: 1, lastModified: Date(),
            tier: .safe, explanation: "x", ruleID: "builtin.worktree.safe",
            cleanupMethod: .toolCommand(command: "git", arguments: ["-C", s.repo.path, "worktree", "remove", w.path])
        )
        let (eng, _, _) = try makeHarness(scenario: s)
        let plan = await eng.plan([item])
        XCTAssertEqual(plan.entries[0].blockers, [.toolCommandNotAllowed(reason: "only built-in scanners may run a command")])
    }

    func test256ByteAndSpacePathsAreReportOnly() async throws {
        let s = try WorktreeScenario()
        _ = try s.ffMerged()
        let space = try s.wt("wt space", branch: "wt-space", commit: true)
        try s.fx.git(["merge", "--ff-only", "-q", "wt-space"], in: s.repo)
        try s.advanceOrigin()

        // Build a nested dir path > 255 bytes.
        let deepParent = s.wtRoot.appendingPathComponent(String(repeating: "longdir/", count: 28))
        try FileManager.default.createDirectory(at: deepParent, withIntermediateDirectories: true)
        let longWT = deepParent.appendingPathComponent("wt256")
        try s.fx.addWorktree(s.repo, longWT, branch: "longwt")
        try s.fx.commit(longWT, file: "a.txt", msg: "long")
        try s.fx.git(["merge", "--ff-only", "-q", "longwt"], in: s.repo)
        try s.advanceOrigin()
        XCTAssertGreaterThan(longWT.path.utf8.count, 255)

        let inv = try s.inventory()
        let res = await inv.refresh(settings: AppSettings())
        let byName = Dictionary(uniqueKeysWithValues: res.rows.map { ($0.name, $0) })

        let spaceItem = WorktreeInventory.scanItem(for: try XCTUnwrap(byName["wt space"]))
        XCTAssertEqual(spaceItem.cleanupMethod, .none)
        XCTAssertFalse(spaceItem.isSelectable)

        let longItem = WorktreeInventory.scanItem(for: try XCTUnwrap(byName["wt256"]))
        XCTAssertEqual(longItem.cleanupMethod, .none)
        XCTAssertFalse(longItem.isSelectable)

        let ffItem = WorktreeInventory.scanItem(for: try XCTUnwrap(byName["ff"]))
        XCTAssertTrue(ffItem.isSelectable)
        _ = space
    }

    func testFFMergedRemovedBranchKeptAndNoTrashCalls() async throws {
        let s = try WorktreeScenario()
        let w = try s.ffMerged()
        let trash = SpyTrash()
        let (eng, _, auditURL) = try makeHarness(scenario: s, trash: trash)
        let item = try await firstSafeItem(in: s)
        let plan = await eng.plan([item])
        XCTAssertTrue(plan.entries[0].isExecutable, "\(plan.entries[0].blockers)")
        let snap = try XCTUnwrap(plan.entries[0].toolCommand)
        XCTAssertFalse(snap.argv.contains("--force"))

        let report = try await eng.execute(plan)
        guard case .ranCommand(0) = report.results[0].outcome else {
            return XCTFail("expected ranCommand(0), got \(report.results[0].outcome)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: w.path))
        let listed = try s.fx.git(["worktree", "list", "--porcelain"], in: s.repo)
        XCTAssertFalse(listed.contains(w.path))
        // Local branch is kept.
        let branchOID = try s.fx.git(["rev-parse", "--verify", "refs/heads/ff"], in: s.repo)
        XCTAssertFalse(branchOID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertTrue(trash.box.calls.isEmpty)

        // Audit log has intent settled into outcome with matching intentID.
        let records = try AuditLog.read(auditURL)
        XCTAssertEqual(records.map(\.result), ["intent", "ran"])
        XCTAssertNotNil(records[0].intentID)
        XCTAssertEqual(records[0].intentID, records[1].intentID)
        XCTAssertEqual(records[1].command, snap.command)
        XCTAssertEqual(records[1].exitStatus, 0)
        XCTAssertNotNil(records[1].durationMs)
    }

    func testSquashMergedWorktreeRemoved() async throws {
        let s = try WorktreeScenario()
        let w = try s.squashMerged(name: "sqp", pushBranch: true)
        let (eng, _, _) = try makeHarness(scenario: s)
        let item = try await firstSafeItem(in: s)
        let plan = await eng.plan([item])
        XCTAssertTrue(plan.entries[0].isExecutable, "\(plan.entries[0].blockers)")
        let report = try await eng.execute(plan)
        guard case .ranCommand(0) = report.results[0].outcome else {
            return XCTFail("expected ranCommand(0), got \(report.results[0].outcome)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: w.path))
        XCTAssertFalse(try s.fx.git(["rev-parse", "--verify", "refs/heads/sqp"], in: s.repo).isEmpty)
    }

    func testUntrackedFileAfterPlanBlocksAndRaceRefusesViaGit() async throws {
        let s = try WorktreeScenario()
        let w = try s.ffMerged()
        let (eng, _, _) = try makeHarness(scenario: s)
        let item = try await firstSafeItem(in: s)
        let plan = await eng.plan([item])
        XCTAssertTrue(plan.entries[0].isExecutable)

        // Write untracked file after plan -> re-check blocks before git runs.
        try s.fx.write(w, "untracked.txt", "keep me\n")
        let report = try await eng.execute(plan)
        guard case .skipped = report.results[0].outcome else {
            return XCTFail("expected skipped, got \(report.results[0].outcome)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: w.path))

        // Simulate race window by bypassing re-validation -> git itself refuses without --force.
        let (_, performer, _) = try makeHarness(scenario: s, skipRevalidate: true)
        let (_, snap) = await performer.planCheck(item, probes: ToolProbeCache())
        let race = await performer.execute(item, expected: snap)
        guard case .ran(.skipped(let blockers), _) = race else {
            return XCTFail("expected git refusal skipped, got \(race)")
        }
        guard case .toolRefused(let tool, let reason)? = blockers.first else {
            return XCTFail("expected toolRefused, got \(blockers)")
        }
        XCTAssertEqual(tool, "git")
        XCTAssertFalse(reason.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: w.path))
    }

    func testHeadMoveAfterPlanBlocks() async throws {
        let s = try WorktreeScenario()
        let w = try s.ffMerged()
        let future = Date().addingTimeInterval(86400 * 30)
        let (eng, _, _) = try makeHarness(scenario: s, now: future)
        let item = try await firstSafeItem(in: s, now: future)
        let plan = await eng.plan([item])
        XCTAssertTrue(plan.entries[0].isExecutable)

        // Advance HEAD on ff after plan.
        try s.fx.commit(w, file: "after.txt", msg: "new commit")
        let report = try await eng.execute(plan)
        guard case .skipped(let b) = report.results[0].outcome else {
            return XCTFail("expected skipped, got \(report.results[0].outcome)")
        }
        XCTAssertFalse(b.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: w.path))
    }

    func testProcessCWDAndOpenFilesAndNilSourcesBlock() async throws {
        let s = try WorktreeScenario()
        let w = try s.ffMerged()
        let procs = MutableProcessTable([])
        let inUse = MutableUsageSource([])
        let (eng, _, _) = try makeHarness(scenario: s, processes: procs, inUse: inUse)
        let item = try await firstSafeItem(in: s)
        let plan = await eng.plan([item])
        XCTAssertTrue(plan.entries[0].isExecutable)

        // 1. Process cwd appears in worktree
        procs.set([ProcessRecord(pid: 888, ppid: 1, name: "claude", cwd: w.path)])
        let r1 = try await eng.execute(plan)
        guard case .skipped(let b1) = r1.results[0].outcome else { return XCTFail("\(r1.results[0].outcome)") }
        XCTAssertEqual(b1.map(\.code), ["inUse"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: w.path))

        // 2. Nil in-use source -> inUseUnknown (fail closed)
        let (_, pNil, _) = try makeHarness(scenario: s, processes: MutableProcessTable([]), inUse: FakeUsageSource(nil))
        let (bNil, _) = await pNil.planCheck(item, probes: ToolProbeCache())
        XCTAssertEqual(bNil, [.inUseUnknown])

        // 3. Unreadable process table -> inUseUnknown (fail closed)
        let (_, pTableNil, _) = try makeHarness(scenario: s, processes: MutableProcessTable(nil), inUse: MutableUsageSource([]))
        let (bTableNil, _) = await pTableNil.planCheck(item, probes: ToolProbeCache())
        XCTAssertEqual(bTableNil, [.inUseUnknown])

        // 4. Open file holder -> inUse
        let hold = ProcessHold(pid: 777, name: "vim", uid: getuid(), openPaths: [w.path + "/README.md"])
        let (_, pOpen, _) = try makeHarness(scenario: s, processes: MutableProcessTable([]), inUse: FakeUsageSource([hold]))
        let (bOpen, _) = await pOpen.planCheck(item, probes: ToolProbeCache())
        XCTAssertEqual(bOpen, [.inUse(process: "vim", pid: 777)])
    }

    func testLockedAndMainWorktreeBlocked() async throws {
        let s = try WorktreeScenario()
        let w = try s.ffMerged()
        let (eng, _, _) = try makeHarness(scenario: s)
        let item = try await firstSafeItem(in: s)
        let plan = await eng.plan([item])
        try s.fx.git(["worktree", "lock", w.path], in: s.repo)
        let report = try await eng.execute(plan)
        guard case .skipped(let b) = report.results[0].outcome else { return XCTFail("\(report.results[0].outcome)") }
        XCTAssertEqual(b.map(\.code), ["worktreeNotSafe"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: w.path))

        let mainItem = ScanItem(
            url: s.repo, displayName: "proj", tool: .git, category: .worktree,
            project: ProjectRef(rootURL: s.repo),
            sizeAllocated: 1, sizeLogical: 1, fileCount: 1, lastModified: Date(),
            tier: .safe, explanation: "x", ruleID: WorktreeToolCommands.ruleID,
            cleanupMethod: .toolCommand(command: "git", arguments: ["-C", s.repo.path, "worktree", "remove", s.repo.path])
        )
        let mainPlan = await eng.plan([mainItem])
        XCTAssertFalse(mainPlan.entries[0].isExecutable)
    }

    func testIntentWriteFailureNeverCallsGit() async throws {
        let s = try WorktreeScenario()
        let w = try s.ffMerged()
        try Data("block".utf8).write(to: URL(fileURLWithPath: s.fx.tmp.path("file")))
        let badLog = URL(fileURLWithPath: s.fx.tmp.path("file/audit.jsonl"))
        let runner = FakeToolRunner()
        let (_, performer, _) = try makeHarness(scenario: s, runner: runner, auditURL: badLog)
        let item = try await firstSafeItem(in: s)
        let (blockers, snap) = await performer.planCheck(item, probes: ToolProbeCache())
        XCTAssertTrue(blockers.isEmpty, "\(blockers)")
        let exec = await performer.execute(item, expected: snap)
        guard case .blocked(let b, _) = exec else { return XCTFail("expected blocked, got \(exec)") }
        XCTAssertEqual(b, [.auditIntentNotWritten])
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: w.path))
    }

    func testOrcaOkFalseFailsWithoutGitFallbackAndOkTrueSucceeds() async throws {
        let s = try WorktreeScenario()
        let w = try s.ffMerged()
        let orcaFail = try writeFakeScript(in: s.fx.tmp, name: "orca", body: "echo '{\"ok\":false,\"error\":\"busy\"}'; exit 0")
        let (engFail, _, _) = try makeHarness(scenario: s, orcaPath: orcaFail)
        let orcaRow = OrcaListResult(rows: [OrcaWorktreeRow(path: w.path, branch: "ff", lastActivityAt: Date().addingTimeInterval(-86400))])
        let item = try await firstSafeItem(in: s, orca: orcaRow)
        guard case .toolCommand(let cmd, _) = item.cleanupMethod else { return XCTFail("expected toolCommand") }
        XCTAssertEqual(cmd, "orca")

        let planFail = await engFail.plan([item])
        XCTAssertTrue(planFail.entries[0].isExecutable, "\(planFail.entries[0].blockers)")
        let repFail = try await engFail.execute(planFail)
        guard case .failed(let msg) = repFail.results[0].outcome else { return XCTFail("\(repFail.results[0].outcome)") }
        XCTAssertTrue(msg.contains("busy"), msg)
        XCTAssertTrue(FileManager.default.fileExists(atPath: w.path))

        // Now test ok:true removes the worktree via real git in the script, keeping branch.
        let gitBin = try XCTUnwrap(WorktreeToolCommands.defaultGitCandidates().first)
        let orcaOK = try writeFakeScript(
            in: s.fx.tmp, name: "orca",
            body: "\"\(gitBin)\" -C \"\(s.repo.path)\" worktree remove \"\(w.path)\" >/dev/null && echo '{\"ok\":true}'"
        )
        let (engOK, _, _) = try makeHarness(scenario: s, orcaPath: orcaOK)
        let planOK = await engOK.plan([item])
        XCTAssertTrue(planOK.entries[0].isExecutable, "planOK blocked: \(planOK.entries[0].blockers)")
        let repOK = try await engOK.execute(planOK)
        guard case .ranCommand(0) = repOK.results[0].outcome else { return XCTFail("\(repOK.results[0].outcome)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: w.path))
        XCTAssertFalse(try s.fx.git(["rev-parse", "--verify", "refs/heads/ff"], in: s.repo).isEmpty)
    }

    func testMissingBranchAfterRemovalIsReportedWithoutRecreating() async throws {
        let s = try WorktreeScenario()
        let w = try s.ffMerged()
        let gitBin = try XCTUnwrap(WorktreeToolCommands.defaultGitCandidates().first)
        let orcaDeletesBranch = try writeFakeScript(
            in: s.fx.tmp, name: "orca",
            body: "\"\(gitBin)\" -C \"\(s.repo.path)\" worktree remove \"\(w.path)\" >/dev/null && \"\(gitBin)\" -C \"\(s.repo.path)\" branch -D ff >/dev/null && echo '{\"ok\":true}'"
        )
        let (eng, _, auditURL) = try makeHarness(scenario: s, orcaPath: orcaDeletesBranch)
        let orcaRow = OrcaListResult(rows: [OrcaWorktreeRow(path: w.path, branch: "ff", lastActivityAt: Date().addingTimeInterval(-86400))])
        let item = try await firstSafeItem(in: s, orca: orcaRow)
        let plan = await eng.plan([item])
        let report = try await eng.execute(plan)
        guard case .failed(let msg) = report.results[0].outcome else { return XCTFail("\(report.results[0].outcome)") }
        XCTAssertTrue(msg.contains("Branch missing after removal"), msg)
        let records = try AuditLog.read(auditURL)
        XCTAssertEqual(records.last?.result, "failed")
        XCTAssertTrue(records.last?.error?.contains("Branch missing after removal") == true)
        // Must NOT re-create the branch.
        let check = try s.fx.git(["rev-parse", "--verify", "refs/heads/ff"], in: s.repo, allowFail: true)
        XCTAssertTrue(check.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}
