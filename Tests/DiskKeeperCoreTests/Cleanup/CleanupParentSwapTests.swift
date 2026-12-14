import Darwin
import Foundation
import XCTest
@testable import DiskKeeperCore

/// Runs `onSnapshot` once, the first time it is armed and the engine asks for a process snapshot. The engine takes that
/// snapshot after the fast checks and right before the Trash move, so this is where an attacker's swap lands.
private final class SwapOnSnapshot: ProcessUsageSource, @unchecked Sendable {
    private let lock = NSLock()
    private var action: (() -> Void)?
    func arm(_ a: @escaping () -> Void) { lock.lock(); action = a; lock.unlock() }
    func snapshot(userID: uid_t) -> [ProcessHold]? {
        lock.lock(); let a = action; action = nil; lock.unlock()
        a?()
        return []
    }
}

/// #157 M1: a parent folder swapped after validation must make the Trash move refuse, not move the wrong item.
final class CleanupParentSwapTests: CleanupTestCase {
    private let old = Date(timeIntervalSince1970: 1_577_836_800)   // 2020-01-01: not "modified recently"
    private let source = SwapOnSnapshot()

    private func engine() throws -> CleanupEngine {
        CleanupEngine(pathGuard: try makeGuard(), auditLog: AuditLog(fileURL: auditURL),
                      trash: DirectoryTrash(root: trashDir), runningApps: FakeRunningApps(), inUse: source)
    }

    private func aged(_ rel: String) throws -> ScanItem {
        try setMTime(fx.path(rel + "/f"), old)
        try setMTime(fx.path(rel), old)
        return try item(rel)
    }

    func testParentReplacedBySymlinkAfterFastChecksIsRefused() async throws {
        try fx.file("home/cache/x/f", bytes: 10); try fx.file("home/other/x/f", bytes: 10)
        let it = try aged("home/cache/x")
        let e = try engine()
        let plan = await e.plan([it])
        XCTAssertTrue(plan.entries[0].isExecutable, "\(plan.entries[0].blockers)")
        source.arm { [fx = fx!] in
            try? FileManager.default.moveItem(atPath: fx.path("home/cache"), toPath: fx.path("home/cache-away"))
            try? fx.symlink("home/cache", to: fx.path("home/other"))
        }
        let report = try await e.execute(plan)
        XCTAssertEqual(skippedCodes(report.results[0].outcome), ["symlinkInParentChain"], "\(report.results[0].outcome)")
        XCTAssertTrue(exists("home/other/x/f"), "the decoy must not move")
        XCTAssertTrue(exists("home/cache-away/x/f"))
        XCTAssertTrue(trashContents().isEmpty)
        XCTAssertEqual(try AuditLog.read(auditURL)[0].result, "skipped")
    }

    func testAncestorReplacedBySymlinkAfterFastChecksIsRefused() async throws {
        try fx.file("home/a/cache/x/f", bytes: 10); try fx.file("home/b/cache/x/f", bytes: 10)
        let it = try aged("home/a/cache/x")
        let e = try engine()
        let plan = await e.plan([it])
        XCTAssertTrue(plan.entries[0].isExecutable, "\(plan.entries[0].blockers)")
        source.arm { [fx = fx!] in
            try? FileManager.default.moveItem(atPath: fx.path("home/a"), toPath: fx.path("home/a-away"))
            try? fx.symlink("home/a", to: fx.path("home/b"))
        }
        let report = try await e.execute(plan)
        XCTAssertEqual(skippedCodes(report.results[0].outcome), ["identityChanged"], "\(report.results[0].outcome)")
        XCTAssertTrue(exists("home/b/cache/x/f"), "the decoy must not move")
        XCTAssertTrue(trashContents().isEmpty)
    }

    func testParentReplacedByLookalikeFolderIsRefused() async throws {
        try fx.file("home/cache/x/f", bytes: 10)
        let it = try aged("home/cache/x")
        let e = try engine()
        let plan = await e.plan([it])
        source.arm { [fx = fx!] in
            try? FileManager.default.moveItem(atPath: fx.path("home/cache"), toPath: fx.path("home/cache-away"))
            _ = try? fx.file("home/cache/x/f", bytes: 10)
        }
        let report = try await e.execute(plan)
        XCTAssertEqual(skippedCodes(report.results[0].outcome), ["identityChanged"], "\(report.results[0].outcome)")
        XCTAssertTrue(exists("home/cache/x/f"))
        XCTAssertTrue(trashContents().isEmpty)
    }

    func testUnswappedItemIsStillTrashed() async throws {
        try fx.file("home/cache/x/f", bytes: 10)
        let it = try aged("home/cache/x")
        let e = try engine()
        let report = try await e.execute(await e.plan([it]))
        guard case .trashed = report.results[0].outcome else { return XCTFail("\(report.results[0].outcome)") }
        XCTAssertFalse(exists("home/cache/x"))
    }

    /// Keeps swapping a folder and a symlink to a look-alike with RENAME_SWAP, so the path `home/cache` flips between the
    /// real parent and the decoy at every instant, while the engine executes. A single fixed swap point cannot show
    /// this race; the loop does. The wrong move (decoy item gone) must never happen, in any iteration.
    func testRaceLoopNeverMovesTheDecoy() async throws {
        let iterations = 300
        var wrong = 0, trashedRight = 0, refused = 0
        for _ in 0..<iterations {
            let dir = try TemporaryDirectory()
            try dir.dir("Trash"); try dir.dir("audit")
            try dir.file("home/cache/x/f", bytes: 10); try dir.file("home/decoy/x/f", bytes: 10)
            try dir.symlink("home/lnk", to: dir.path("home/decoy"))
            for rel in ["home/cache/x/f", "home/cache/x", "home/cache", "home/decoy/x/f", "home/decoy/x", "home/decoy"] { try setMTime(dir.path(rel), old) }
            let url = URL(fileURLWithPath: dir.path("home/cache/x"))
            let r = try FileSizer().sizeBlocking(of: url)
            let it = ScanItem(url: url, displayName: "x", tool: .claudeCode, category: .buildArtifact, sizeAllocated: r.allocatedBytes,
                              sizeLogical: r.logicalBytes, fileCount: r.fileCount, lastModified: r.newestModification,
                              tier: .safe, explanation: "test", ruleID: "r.test")
            let e = CleanupEngine(pathGuard: try ProtectedPaths(homeDirectory: dir.path("home"), temporaryDirectory: dir.path("tmp")),
                                  auditLog: AuditLog(fileURL: dir.url.appendingPathComponent("audit/audit.jsonl")),
                                  trash: DirectoryTrash(root: dir.url.appendingPathComponent("Trash")), runningApps: FakeRunningApps())
            let plan = await e.plan([it])
            XCTAssertTrue(plan.entries[0].isExecutable, "\(plan.entries[0].blockers)")
            let a = dir.path("home/cache"), b = dir.path("home/lnk")
            let stop = Flag()
            let swapper = Thread { while !stop.value { _ = renamex_np(a, b, UInt32(RENAME_SWAP)) } }
            swapper.start()
            let report = try await e.execute(plan)
            stop.set()
            while !swapper.isFinished { try await Task.sleep(nanoseconds: 1_000_000) }
            // Whichever name the folders ended under, the decoy's item must still be in the decoy folder.
            var st = stat()
            if lstat(dir.path("home/decoy/x/f"), &st) != 0 { wrong += 1 }
            switch report.results[0].outcome {
            case .trashed: trashedRight += 1
            default: refused += 1
            }
        }
        XCTAssertEqual(wrong, 0, "wrong folder moved in \(wrong)/\(iterations) runs (trashed \(trashedRight), refused \(refused))")
        print("race-loop: wrong=\(wrong) trashed=\(trashedRight) refused=\(refused) of \(iterations)")
    }

    // MARK: #237 / #168: fail closed when the pinned parent cannot be addressed by inode

    /// volfs "unavailable": the engine must refuse, never fall back to the plain path.
    func testVolfsUnavailableRefusesAndNeverMoves() async throws {
        try fx.file("home/cache/x/f", bytes: 10)
        let it = try aged("home/cache/x")
        let e = try engine()
        await e.setVolumeResolver { _, _, _ in nil }
        let report = try await e.execute(await e.plan([it]))
        XCTAssertEqual(skippedCodes(report.results[0].outcome), ["identityChanged"], "\(report.results[0].outcome)")
        XCTAssertTrue(exists("home/cache/x/f"), "the item must stay")
        XCTAssertTrue(trashContents().isEmpty)
        XCTAssertEqual(try AuditLog.read(auditURL)[0].result, "skipped")
    }

    /// The old race, made deterministic: volfs unavailable and the parent swapped for a link to a look-alike at the swap point.
    func testVolfsUnavailableWithSwapNeverMovesTheDecoy() async throws {
        try fx.file("home/cache/x/f", bytes: 10); try fx.file("home/other/x/f", bytes: 10)
        let it = try aged("home/cache/x")
        let e = try engine()
        await e.setVolumeResolver { _, _, _ in nil }
        let plan = await e.plan([it])
        source.arm { [fx = fx!] in
            try? FileManager.default.moveItem(atPath: fx.path("home/cache"), toPath: fx.path("home/cache-away"))
            try? fx.symlink("home/cache", to: fx.path("home/other"))
        }
        let report = try await e.execute(plan)
        guard case .skipped = report.results[0].outcome else { return XCTFail("\(report.results[0].outcome)") }
        XCTAssertTrue(exists("home/other/x/f"), "the decoy must not move")
        XCTAssertTrue(trashContents().isEmpty)
    }

    func testMissingParentIsReportedAsMissing() async throws {
        try fx.file("home/cache/x/f", bytes: 10)
        let it = try aged("home/cache/x")
        let e = try engine()
        let plan = await e.plan([it])
        try FileManager.default.removeItem(atPath: fx.path("home/cache"))
        let report = try await e.execute(plan)
        XCTAssertEqual(skippedCodes(report.results[0].outcome), ["missing"], "\(report.results[0].outcome)")
    }

    // MARK: permanent delete post-check

    private func permanentEngine(remover: any ItemRemover) throws -> CleanupEngine {
        var o = CleanupOptions(); o.requestPermanentDelete = true; o.permanentDeleteEnabled = true
        return CleanupEngine(pathGuard: try makeGuard(), auditLog: AuditLog(fileURL: auditURL),
                             trash: DirectoryTrash(root: trashDir), remover: remover, runningApps: FakeRunningApps(), options: o)
    }

    func testPermanentDeleteVerifiedWhenGone() async throws {
        try fx.file("home/cache/x/f", bytes: 10)
        let it = try aged("home/cache/x")
        let e = try permanentEngine(remover: FileManagerRemover())
        let report = try await e.execute(await e.plan([it]))
        XCTAssertEqual(report.results[0].outcome, .deleted)
        XCTAssertFalse(exists("home/cache/x"))
        XCTAssertEqual(try AuditLog.read(auditURL)[0].result, "deleted")
        XCTAssertEqual(try AuditLog.read(auditURL)[0].path, fx.path("home/cache/x"))
    }

    /// A remover that reports success but leaves the item: not "deleted".
    func testPermanentDeleteFailsWhenTheItemIsStillThere() async throws {
        try fx.file("home/cache/x/f", bytes: 10)
        let it = try aged("home/cache/x")
        let e = try permanentEngine(remover: RecordingRemover())
        let report = try await e.execute(await e.plan([it]))
        guard case .failed = report.results[0].outcome else { return XCTFail("\(report.results[0].outcome)") }
        XCTAssertEqual(try AuditLog.read(auditURL)[0].result, "failed")
    }

    /// The parent is swapped while the removal runs: reported as failed, with the decoy untouched.
    func testPermanentDeleteReportsAParentSwappedDuringRemoval() async throws {
        try fx.file("home/cache/x/f", bytes: 10); try fx.file("home/other/x/f", bytes: 10)
        let it = try aged("home/cache/x")
        let swapper = SwappingRemover { [fx = fx!] in
            try? FileManager.default.moveItem(atPath: fx.path("home/cache"), toPath: fx.path("home/cache-away"))
            try? fx.symlink("home/cache", to: fx.path("home/other"))
        }
        let e = try permanentEngine(remover: swapper)
        let report = try await e.execute(await e.plan([it]))
        guard case .failed(let why) = report.results[0].outcome else { return XCTFail("\(report.results[0].outcome)") }
        XCTAssertTrue(why.contains("parent folder changed"), why)
        XCTAssertTrue(exists("home/other/x/f"))
    }

    func testRemoverThroughVolumePathDeletesTheRealTree() throws {
        try fx.file("home/cache/x/deep/f", bytes: 10)
        guard let pin = ParentPin(parentOf: fx.path("home/cache/x")) else { return XCTFail("pin") }
        var st = stat(); XCTAssertEqual(lstat(fx.path("home/cache/x"), &st), 0)
        let fp = ItemFingerprint(device: Int32(truncatingIfNeeded: st.st_dev), inode: UInt64(st.st_ino), kind: .directory, ownerUID: UInt32(st.st_uid))
        guard let vol = pin.volumePath(for: fx.path("home/cache/x"), expected: fp) else { throw XCTSkip("volfs not available here") }
        try FileManagerRemover().removeItem(atPath: vol)
        XCTAssertFalse(exists("home/cache/x"))
    }
}

private final class SwappingRemover: ItemRemover, @unchecked Sendable {
    private let swap: @Sendable () -> Void
    init(_ swap: @escaping @Sendable () -> Void) { self.swap = swap }
    func removeItem(atPath path: String) throws {
        try FileManager.default.removeItem(atPath: path)
        swap()
    }
}
