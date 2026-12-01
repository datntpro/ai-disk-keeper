import Darwin
import Foundation
import XCTest
@testable import DiskKeeperCore

private struct FakeVolumeInfo: VolumeInfoProviding {
    let availableBytes: Int64
    func info(forPath path: String) async throws -> VolumeInfo {
        VolumeInfo(mountPath: "/", totalBytes: 500_000_000_000, availableBytes: availableBytes,
                   availableForImportantUsage: availableBytes)
    }
}

final class LogArchiverTests: CleanupTestCase {
    private let veryOld = Date(timeIntervalSince1970: 1_577_836_800) // 2020-01-01
    private var env: PathEnvironment!

    override func setUpWithError() throws {
        try super.setUpWithError()
        env = PathEnvironment(home: home, temporaryDirectory: fx.path("tmp"))
    }

    private func makeSession(rel: String, rule: String = "claude-code.transcripts",
                             tool: ToolID = .claudeCode, tier: RiskTier = .safe,
                             modified: Date? = nil, sizeBytes: Int = 8192,
                             projectID: String? = nil) throws -> ScanItem {
        let data = Data(repeating: 0x41, count: sizeBytes)
        let path = fx.path(rel)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: path))
        let m = modified ?? veryOld
        try setMTime(path, m)
        let url = URL(fileURLWithPath: path)
        let r = try FileSizer().sizeBlocking(of: url)
        return ScanItem(url: url, displayName: url.lastPathComponent, tool: tool, category: .aiToolData,
                        project: projectID.map { ProjectRef(id: $0, displayName: $0) },
                        sizeAllocated: r.allocatedBytes, sizeLogical: r.logicalBytes, fileCount: r.fileCount,
                        lastModified: r.newestModification, tier: tier, explanation: "test", ruleID: rule,
                        cleanupMethod: .trash)
    }

    private func makeArchiveEngine(volumeBytes: Int64 = 10_000_000_000,
                                   inUse: (any ProcessUsageSource)? = FakeUsageSource([]),
                                   statFile: (@Sendable (String) -> LogArchiver.StatResult)? = nil,
                                   options: CleanupOptions = .init(),
                                   afterPartialWrite: (@Sendable (URL) throws -> Void)? = nil,
                                   beforeUnlink: (@Sendable (String) throws -> Void)? = nil) throws -> (CleanupEngine, LogArchiver) {
        let audit = AuditLog(fileURL: auditURL)
        let guardObj = try makeGuard()
        let archiver = LogArchiver(
            environment: env,
            pathGuard: guardObj,
            volumeInfo: FakeVolumeInfo(availableBytes: volumeBytes),
            auditLog: audit,
            statFile: statFile
        )
        archiver.afterPartialWrite = afterPartialWrite
        archiver.beforeUnlink = beforeUnlink
        let engine = CleanupEngine(
            pathGuard: guardObj,
            auditLog: audit,
            trash: DirectoryTrash(root: trashDir),
            runningApps: FakeRunningApps(),
            options: options,
            archiver: archiver,
            inUse: inUse
        )
        return (engine, archiver)
    }

    func testRoundTripCompressAndRestoreAndPermissionsAndIntent() async throws {
        // 6 sessions: newest 5 are kept, oldest 1 is compressed.
        var items: [ScanItem] = []
        for i in 0..<6 {
            let d = veryOld.addingTimeInterval(Double(i) * 86_400)
            items.append(try makeSession(rel: "home/.claude/projects/projA/s\(i).jsonl", modified: d, sizeBytes: 16_384, projectID: "/projA"))
        }
        let target = items[0]
        let (engine, archiver) = try makeArchiveEngine()

        let plan = await engine.plan([target], duplicateGroups: [:], action: .compress)
        XCTAssertEqual(plan.entries.count, 1)
        XCTAssertEqual(plan.entries[0].action, .compress)
        XCTAssertTrue(plan.entries[0].isExecutable, "\(plan.entries[0].blockers)")
        XCTAssertNotNil(plan.entries[0].estimatedArchiveBytes)

        let report = try await engine.execute(plan)
        guard case .archived(let archivePath)? = report.results.first?.outcome else {
            return XCTFail("expected archived, got \(report.results)")
        }
        XCTAssertFalse(exists("home/.claude/projects/projA/s0.jsonl"), "original must be removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: archivePath))
        XCTAssertTrue(archivePath.hasPrefix(LogArchiver.archiveRootURL(environment: env).path + "/claude-code/"))

        // Permissions: archive dir 0700, .gz file 0600.
        var dirSt = stat(); var fileSt = stat()
        XCTAssertEqual(lstat(LogArchiver.archiveRootURL(environment: env).path, &dirSt), 0)
        XCTAssertEqual(dirSt.st_mode & 0o777, 0o700)
        XCTAssertEqual(lstat(archivePath, &fileSt), 0)
        XCTAssertEqual(fileSt.st_mode & 0o777, 0o600)

        // Audit log: intent + archived share intentID, and AuditHistory settles the intent.
        let records = try AuditLog.read(auditURL)
        let intents = records.filter { $0.result == "intent" }
        let archived = records.filter { $0.result == "archived" }
        XCTAssertEqual(intents.count, 1)
        XCTAssertEqual(archived.count, 1)
        XCTAssertEqual(intents[0].intentID, archived[0].intentID)
        XCTAssertEqual(archived[0].archivePath, archivePath)
        XCTAssertNotNil(archived[0].sha256)

        let history = try AuditHistoryReader.read(auditURL)
        XCTAssertEqual(history.runs.count, 1)
        XCTAssertEqual(history.runs[0].records.count, 1)
        XCTAssertEqual(history.runs[0].records[0].result, "archived")

        // Restore: round-trips byte-identically and preserves mtime, removes .gz, writes restored run.
        let restored = try await archiver.restore(archivePath: archivePath)
        XCTAssertEqual(restored.restoredPath, target.path)
        XCTAssertTrue(exists("home/.claude/projects/projA/s0.jsonl"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: archivePath))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: target.path)), Data(repeating: 0x41, count: 16_384))
        var restoredSt = stat()
        XCTAssertEqual(lstat(target.path, &restoredSt), 0)
        XCTAssertEqual(restoredSt.st_mtimespec.tv_sec, Int(veryOld.timeIntervalSince1970))

        let recordsAfter = try AuditLog.read(auditURL)
        XCTAssertEqual(recordsAfter.filter { $0.result == "restored" }.count, 1)
    }

    func testRestoreThroughSymlinkedParentCreatesNothing() async throws {
        let items = try (0..<6).map { i in
            try makeSession(rel: "home/.claude/projects/p/s\(i).jsonl",
                            modified: veryOld.addingTimeInterval(Double(i) * 86_400), projectID: "/p")
        }
        let (engine, archiver) = try makeArchiveEngine()
        let report = try await engine.execute(await engine.plan([items[0]], duplicateGroups: [:], action: .compress))
        guard case .archived(let archivePath)? = report.results.first?.outcome else { return XCTFail() }

        let elsewhere = fx.path("elsewhere")
        try FileManager.default.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
        let link = fx.path("home/.claude/projects/linked")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: elsewhere)

        do {
            _ = try await archiver.restore(archivePath: archivePath,
                                           originalPath: link + "/sub/deeper/s0.jsonl", conflictPolicy: .refuse)
            XCTFail("expected unsafeDestination")
        } catch RestoreError.unsafeDestination {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere), [],
                       "nothing may be created through a symlinked parent")
        XCTAssertTrue(FileManager.default.fileExists(atPath: archivePath))
    }

    func testRestoreNeverOverwritesExistingFile() async throws {
        let items = try (0..<6).map { i in
            try makeSession(rel: "home/.claude/projects/p/s\(i).jsonl",
                            modified: veryOld.addingTimeInterval(Double(i) * 86_400), projectID: "/p")
        }
        let (engine, archiver) = try makeArchiveEngine()
        let report = try await engine.execute(await engine.plan([items[0]], duplicateGroups: [:], action: .compress))
        guard case .archived(let archivePath)? = report.results.first?.outcome else { return XCTFail() }

        // Put another file at the original path.
        try Data("new content".utf8).write(to: URL(fileURLWithPath: items[0].path))

        do {
            _ = try await archiver.restore(archivePath: archivePath, conflictPolicy: .refuse)
            XCTFail("expected destinationExists")
        } catch RestoreError.destinationExists {}
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: items[0].path)), Data("new content".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: archivePath))

        // Sibling policy restores without overwriting original.
        let sibling = try await archiver.restore(archivePath: archivePath, conflictPolicy: .writeRestoredSibling)
        XCTAssertTrue(sibling.restoredPath.hasSuffix(".restored.jsonl"))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: items[0].path)), Data("new content".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sibling.restoredPath))
    }

    func testDirectoryItemCodexSessionsRemovesEmptyDir() async throws {
        let base = "home/.codex/sessions/2020/01"
        for day in 1...6 {
            let p = "\(base)/0\(day)/rollout.jsonl"
            _ = try makeSession(rel: p, rule: "codex.sessions", tool: .codex,
                                modified: veryOld.addingTimeInterval(Double(day) * 86_400), sizeBytes: 4096)
            try setMTime(fx.path("\(base)/0\(day)"), veryOld.addingTimeInterval(Double(day) * 86_400))
        }
        let day1 = try item("\(base)/01", rule: "codex.sessions")
        let (engine, _) = try makeArchiveEngine()
        let plan = await engine.plan([day1], duplicateGroups: [:], action: .compress)
        XCTAssertTrue(plan.entries[0].isExecutable, "\(plan.entries[0].blockers)")
        let report = try await engine.execute(plan)
        guard case .archived? = report.results.first?.outcome else { return XCTFail("\(report.results)") }
        XCTAssertFalse(exists("\(base)/01"), "empty day directory should be rmdir'd")
        XCTAssertTrue(exists("\(base)/02"))
    }

    func testMixedTrashAndCompressPlanIsImpossible() async throws {
        let session = try makeSession(rel: "home/.claude/projects/p/s0.jsonl",
                                      modified: veryOld, projectID: "/p")
        for i in 1...5 {
            _ = try makeSession(rel: "home/.claude/projects/p/s\(i).jsonl",
                                modified: veryOld.addingTimeInterval(Double(i) * 86_400), projectID: "/p")
        }
        try fx.file("home/cache/c.bin", bytes: 1024)
        try setMTime(fx.path("home/cache/c.bin"), veryOld)
        let cacheItem = try item("home/cache/c.bin", rule: "dev-caches.go-build")

        let (engine, _) = try makeArchiveEngine()
        let compressPlan = await engine.plan([session, cacheItem], duplicateGroups: [:], action: .compress)
        XCTAssertTrue(compressPlan.entries.allSatisfy { $0.action == .compress })
        XCTAssertTrue(compressPlan.entries[0].isExecutable)
        XCTAssertEqual(compressPlan.entries[1].blockers, [.notCompressible])

        let trashPlan = await engine.plan([session, cacheItem], duplicateGroups: [:], action: .trash)
        XCTAssertTrue(trashPlan.entries.allSatisfy { $0.action == .trash })
    }

    func testFaultInjectionPartialFailureVerifyMismatchAndOriginalChangedBeforeUnlink() async throws {
        for i in 1...5 {
            _ = try makeSession(rel: "home/.claude/projects/p/s\(i).jsonl",
                                modified: veryOld.addingTimeInterval(Double(i) * 86_400), projectID: "/p")
        }
        let s0 = try makeSession(rel: "home/.claude/projects/p/s0.jsonl", modified: veryOld, projectID: "/p")
        struct Boom: Error {}

        // 1. Failure after .partial write, before verify: original intact, no .partial left.
        let (eng1, _) = try makeArchiveEngine(afterPartialWrite: { _ in throw Boom() })
        let r1 = try await eng1.execute(await eng1.plan([s0], duplicateGroups: [:], action: .compress))
        if case .failed? = r1.results.first?.outcome {} else { XCTFail("\(r1.results)") }
        XCTAssertTrue(exists("home/.claude/projects/p/s0.jsonl"))
        XCTAssertFalse(hasAnyPartial(under: LogArchiver.archiveRootURL(environment: env)))

        // 2. Corrupt .partial in hook -> archiveVerifyFailed, original intact, no .partial left.
        let (eng2, _) = try makeArchiveEngine(afterPartialWrite: { url in
            var d = try Data(contentsOf: url)
            d[d.count - 5] ^= 0xFF
            try d.write(to: url)
        })
        let r2 = try await eng2.execute(await eng2.plan([s0], duplicateGroups: [:], action: .compress))
        XCTAssertEqual(skippedCodes(r2.results[0].outcome), ["archiveVerifyFailed"])
        XCTAssertTrue(exists("home/.claude/projects/p/s0.jsonl"))
        XCTAssertFalse(hasAnyPartial(under: LogArchiver.archiveRootURL(environment: env)))

        // 3. Original changed between hash and unlink -> refused, original intact.
        let (eng3, _) = try makeArchiveEngine(beforeUnlink: { path in
            try Data("modified right before unlink".utf8).write(to: URL(fileURLWithPath: path))
        })
        let r3 = try await eng3.execute(await eng3.plan([s0], duplicateGroups: [:], action: .compress))
        XCTAssertEqual(skippedCodes(r3.results[0].outcome), ["identityChanged"])
        XCTAssertTrue(exists("home/.claude/projects/p/s0.jsonl"))
    }

    func testInUseAndRecentMTimeBlockExecuteBeforeWritingPartial() async throws {
        for i in 1...5 {
            _ = try makeSession(rel: "home/.claude/projects/p/s\(i).jsonl",
                                modified: veryOld.addingTimeInterval(Double(i) * 86_400), projectID: "/p")
        }
        let s0 = try makeSession(rel: "home/.claude/projects/p/s0.jsonl", modified: veryOld, projectID: "/p")
        let source = FakeUsageSource([])
        let (engine, _) = try makeArchiveEngine(inUse: source)
        let plan = await engine.plan([s0], duplicateGroups: [:], action: .compress)
        XCTAssertTrue(plan.entries[0].isExecutable)

        // Held at execute time -> inUse, no .partial written.
        source.set([ProcessHold(pid: 88, name: "claude", uid: getuid(), openPaths: [s0.path])])
        let r1 = try await engine.execute(plan)
        XCTAssertEqual(skippedCodes(r1.results[0].outcome), ["inUse"])
        XCTAssertTrue(exists("home/.claude/projects/p/s0.jsonl"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: LogArchiver.archiveRootURL(environment: env).path))

        // Modified < 1h ago -> modifiedRecently (even if archiveMinAgeDays is 0, T20 gate still blocks).
        let recent = try makeSession(rel: "home/.claude/projects/p/s_recent.jsonl",
                                     tier: .review, modified: Date().addingTimeInterval(-600), projectID: "/p")
        let zeroAgeOpts = CleanupOptions(archiveMinAgeDays: 0, archiveKeepNewestPerProject: 0)
        let (zeroAgeEngine, _) = try makeArchiveEngine(inUse: FakeUsageSource([]), options: zeroAgeOpts)
        let p2 = await zeroAgeEngine.plan([recent], duplicateGroups: [:], action: .compress)
        XCTAssertTrue(p2.entries[0].blockers.contains(.modifiedRecently))

        // Also blocked at execute time if touched after plan.
        source.set([])
        let plan3 = await engine.plan([s0], duplicateGroups: [:], action: .compress)
        XCTAssertTrue(plan3.entries[0].isExecutable)
        try setMTime(s0.path, Date().addingTimeInterval(-600))
        let r3 = try await engine.execute(plan3)
        XCTAssertTrue(skippedCodes(r3.results[0].outcome).contains("modifiedRecently"))
    }

    func testAgeKeepNewestDatalessAndInsufficientSpaceBlockers() async throws {
        // 15 days old (< 30 days) -> tooRecentToArchive.
        let tooNew = try makeSession(rel: "home/.claude/projects/p2/new.jsonl",
                                     tier: .review, modified: Date().addingTimeInterval(-15 * 86_400), projectID: "/p2")
        // 5 old sessions -> all 5 blocked by keptRecentSession(5).
        var five: [ScanItem] = []
        for i in 0..<5 {
            five.append(try makeSession(rel: "home/.claude/projects/p3/s\(i).jsonl",
                                        modified: veryOld.addingTimeInterval(Double(i) * 86_400), projectID: "/p3"))
        }
        let (engine, _) = try makeArchiveEngine()
        let pNew = await engine.plan([tooNew], duplicateGroups: [:], action: .compress)
        XCTAssertTrue(pNew.entries[0].blockers.contains(.tooRecentToArchive(minAgeDays: 30)))

        let pFive = await engine.plan(five, duplicateGroups: [:], action: .compress)
        XCTAssertTrue(pFive.entries.allSatisfy { $0.blockers.contains(.keptRecentSession(keepNewest: 5)) })

        // Insufficient space (500 MB free < 1 GB headroom) -> blocked before writing .partial.
        _ = try makeSession(rel: "home/.claude/projects/p3/s_oldest.jsonl",
                            modified: veryOld.addingTimeInterval(-86_400), projectID: "/p3")
        let oldest = try makeSession(rel: "home/.claude/projects/p3/s_oldest2.jsonl",
                                     modified: veryOld.addingTimeInterval(-2 * 86_400), projectID: "/p3")
        let (lowSpaceEngine, _) = try makeArchiveEngine(volumeBytes: 500_000_000)
        let rLow = try await lowSpaceEngine.execute(await lowSpaceEngine.plan([oldest], duplicateGroups: [:], action: .compress))
        XCTAssertEqual(skippedCodes(rLow.results[0].outcome), ["insufficientSpaceForArchive"])
        XCTAssertFalse(hasAnyPartial(under: LogArchiver.archiveRootURL(environment: env)))

        // Dataless flag injected via fake stat -> datalessFile.
        let datalessPath = oldest.path
        let (dlEngine, _) = try makeArchiveEngine(statFile: { p in
            var st = stat()
            let rc = Darwin.lstat(p, &st)
            if p == datalessPath { st.st_flags |= UInt32(SF_DATALESS) }
            return LogArchiver.StatResult(errno: rc == 0 ? 0 : errno, stat: st)
        })
        let pDL = await dlEngine.plan([oldest], duplicateGroups: [:], action: .compress)
        XCTAssertTrue(pDL.entries[0].blockers.contains(.datalessFile))
    }

    func testAppSettingsArchiveDefaultsAndClamping() throws {
        XCTAssertEqual(AppSettings.defaults.archiveMinAgeDays, 30)
        XCTAssertEqual(AppSettings.defaults.archiveKeepNewestPerProject, 5)
        let empty = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(empty.archiveMinAgeDays, 30)
        XCTAssertEqual(empty.archiveKeepNewestPerProject, 5)
        let clamped = try JSONDecoder().decode(AppSettings.self,
                                                 from: Data(#"{"archiveMinAgeDays":0,"archiveKeepNewestPerProject":999}"#.utf8))
        XCTAssertEqual(clamped.archiveMinAgeDays, 1)
        XCTAssertEqual(clamped.archiveKeepNewestPerProject, 50)
    }

    private func hasAnyPartial(under root: URL) -> Bool {
        guard let e = FileManager.default.enumerator(atPath: root.path) else { return false }
        for case let rel as String in e where rel.contains(".partial") { return true }
        return false
    }
}
