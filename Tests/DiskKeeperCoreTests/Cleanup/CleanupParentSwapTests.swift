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
}
