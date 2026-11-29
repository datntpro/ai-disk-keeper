import DiskKeeperCore
import Foundation
@testable import AIDiskKeeperUI

/// Records every call; never touches the filesystem.
actor FakeCleanupEngine: CleanupEngineProtocol {
    /// item id → blockers to attach to that item's entry.
    var blockers: [String: [CleanupBlocker]] = [:]
    private(set) var issuedPlans: [CleanupPlan] = []
    private(set) var executedPlans: [CleanupPlan] = []
    /// The groups passed to the most recent `plan(_:duplicateGroups:)`.
    private(set) var lastDuplicateGroups: [String: DuplicateGroup] = [:]
    private var errors: [CleanupError] = []
    var holdUntilCancelled = false
    var progressSteps: [CleanupProgress] = []

    func setBlockers(_ b: [String: [CleanupBlocker]]) { blockers = b }
    func throwOnce(_ e: CleanupError) { errors.append(e) }
    private var planHeld = false
    func holdPlan(_ v: Bool) { planHeld = v }
    func setHold(_ v: Bool) { holdUntilCancelled = v }
    func setProgress(_ p: [CleanupProgress]) { progressSteps = p }

    func plan(_ items: [ScanItem]) async -> CleanupPlan {
        await plan(items, duplicateGroups: [:])
    }

    func plan(_ items: [ScanItem], duplicateGroups: [String: DuplicateGroup]) async -> CleanupPlan {
        await plan(items, duplicateGroups: duplicateGroups, action: nil)
    }

    func plan(_ items: [ScanItem], duplicateGroups: [String: DuplicateGroup], action: CleanupAction?) async -> CleanupPlan {
        lastDuplicateGroups = duplicateGroups
        while planHeld { try? await Task.sleep(nanoseconds: 5_000_000) }
        let chosen = action ?? .trash
        let entries = items.map {
            CleanupPlanEntry(item: $0, action: chosen, blockers: blockers[$0.id] ?? [], fingerprint: nil,
                             estimatedArchiveBytes: chosen == .compress ? max(0, $0.sizeAllocated / 10) : nil)
        }
        let p = CleanupPlan(createdAt: Date(), entries: entries)
        issuedPlans.append(p)
        return p
    }

    func execute(_ plan: CleanupPlan, progress: (@Sendable (CleanupProgress) -> Void)?) async throws -> CleanupReport {
        executedPlans.append(plan)
        if !errors.isEmpty { throw errors.removeFirst() }
        for p in progressSteps { progress?(p) }
        let startedAt = Date()
        var cancelled = false
        if holdUntilCancelled {
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000) }
            cancelled = true
        }
        let results = plan.executableEntries.map { entry -> CleanupItemResult in
            let outcome: CleanupOutcome
            if cancelled {
                outcome = .notAttempted
            } else if entry.action == .compress {
                outcome = .archived(archivePath: "/tmp/Archives/x.gz")
            } else {
                outcome = .trashed(trashPath: nil)
            }
            return CleanupItemResult(itemID: entry.item.id, path: entry.item.path, bytes: entry.item.sizeAllocated,
                                     action: entry.action, outcome: outcome, finishedAt: Date())
        }
        return CleanupReport(planID: plan.id, startedAt: startedAt, finishedAt: Date(), results: results,
                             wasCancelled: cancelled, auditFailure: nil)
    }
}
