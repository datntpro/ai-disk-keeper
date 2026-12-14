import Darwin
import Foundation

/// Turns a dry-run plan into Trash moves and writes an audit log. See docs/cleanup.md.
///
/// One `CleanupEngine` per app: `execute` is serialized per instance, so two engines on the same audit log and
/// the same disk would run plans concurrently. `CleanupEngineHolder.install` enforces it.
public actor CleanupEngine {
    private var validator: ItemValidator
    /// Rebuilds the protected-path guard (bundled + user protects) at the start of every plan/execute; nil = fixed guard.
    private let guardRefresh: (@Sendable () throws -> ProtectedPaths)?
    private let auditLog: AuditLog
    private let trash: any TrashAdapter
    private let remover: any ItemRemover
    /// Resolves `/.vol/<dev>/<ino>/<name>` for a pinned parent. nil = `ParentPin.volumePath`. A test seam only: it lets a test
    /// make volfs "unavailable" or swap the parent at a fixed point.
    private var volumeResolver: (@Sendable (ParentPin, String, ItemFingerprint?) -> String?)?
    private let toolCommands: ToolCommandPerformer?
    private let archiver: LogArchiver?
    private let archiveSettings: (@Sendable () -> (minAgeDays: Int, keepNewest: Int))?
    private let options: CleanupOptions
    private let now: @Sendable () -> Date
    /// Read fresh at the start of every `plan` and `execute`, then held for that call.
    private let userPolicySource: @Sendable () -> UserPolicy
    private let userPolicyTrustedSource: @Sendable () -> Bool
    private var userPolicy = UserPolicy.empty
    private var policyTrusted = true
    private struct Issued {
        let plan: CleanupPlan
        let monotonic: ContinuousClock.Instant
    }
    private var issued: [UUID: Issued] = [:]
    private var executed: Set<UUID> = []
    /// `execute` is serialized: an actor is reentrant across `await`, and runs share one audit log.
    private var isExecuting = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// In-use snapshot of the current `execute` call, taken right before the first removal and never kept between runs.
    private var runInUse: ItemValidator.InUseSnapshot?
    /// A snapshot older than this is replaced before the next removal (long plans must not rely on a stale reading).
    private static let inUseMaxAge: Duration = .seconds(5)

    public init(pathGuard: ProtectedPaths,
                auditLog: AuditLog,
                trash: any TrashAdapter = FileManagerTrash(),
                remover: any ItemRemover = FileManagerRemover(),
                runningApps: any RunningAppChecking = UnknownRunningApps(),
                options: CleanupOptions = .init(),
                userID: uid_t = getuid(),
                appPolicy: ApplicationBundlePolicy? = nil,
                toolCommands: ToolCommandPerformer? = nil,
                archiver: LogArchiver? = nil,
                archiveSettings: (@Sendable () -> (minAgeDays: Int, keepNewest: Int))? = nil,
                inUse: (any ProcessUsageSource)? = nil,
                userPolicy: @escaping @Sendable () -> UserPolicy = { .empty },
                userPolicyTrusted: @escaping @Sendable () -> Bool = { true },
                guardRefresh: (@Sendable () throws -> ProtectedPaths)? = nil,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.validator = ItemValidator(pathGuard: pathGuard, userID: userID, runningApps: runningApps,
                                       tolerance: options.tolerance, appPolicy: appPolicy,
                                       toolCommandsAvailable: toolCommands != nil,
                                       inUse: inUse, now: now)
        self.toolCommands = toolCommands
        self.archiver = archiver
        self.archiveSettings = archiveSettings
        self.auditLog = auditLog
        self.trash = trash
        self.remover = remover
        self.options = options
        self.now = now
        self.userPolicySource = userPolicy
        self.userPolicyTrustedSource = userPolicyTrusted
        self.guardRefresh = guardRefresh
    }

    func setVolumeResolver(_ r: (@Sendable (ParentPin, String, ItemFingerprint?) -> String?)?) { volumeResolver = r }

    /// A protect added in Settings → Rules after launch guards items that are already listed. If rebuilding fails the
    /// previous guard stays (it was built from rules that loaded).
    private func refreshGuard() {
        guard let guardRefresh, let fresh = try? guardRefresh() else { return }
        validator.pathGuard = fresh
    }

    // MARK: Plan (dry run)

    /// Dry run. Never mutates anything. Records the plan id as issued. Duplicate items are blocked
    /// (`duplicateGroupUnknown`) because no groups were passed: use ``plan(_:duplicateGroups:)``.
    public func plan(_ items: [ScanItem]) async -> CleanupPlan {
        await plan(items, duplicateGroups: [:], action: nil)
    }

    /// Dry run with the duplicate groups the items came from (keyed by `ScanItem.groupID`). Enforces the
    /// keep-one invariant: at least one unselected copy must still exist and hold the same content.
    public func plan(_ items: [ScanItem], duplicateGroups: [String: DuplicateGroup]) async -> CleanupPlan {
        await plan(items, duplicateGroups: duplicateGroups, action: nil)
    }

    /// Dry run for an explicit plan-wide action (`nil` derives from `options`). A mixed trash + compress plan is impossible.
    public func plan(_ items: [ScanItem], duplicateGroups: [String: DuplicateGroup] = [:],
                     action overrideAction: CleanupAction?) async -> CleanupPlan {
        let action: CleanupAction = overrideAction
            ?? (options.requestCompress ? .compress : (options.requestPermanentDelete ? .deletePermanently : .trash))
        refreshGuard()
        let policy = userPolicySource()
        let trusted = userPolicyTrustedSource()
        let resolvedArchive: (minAgeDays: Int, keepNewest: Int) = archiveSettings?()
            ?? (minAgeDays: options.archiveMinAgeDays, keepNewest: options.archiveKeepNewestPerProject)
        let keptNewest = action == .compress
            ? LogArchivePolicy.keptNewestPaths(for: items, keepNewest: resolvedArchive.keepNewest)
            : []
        var blockers: [[CleanupBlocker]] = []
        var fingerprints: [ItemFingerprint?] = []
        var appBundles: [AppBundleFingerprint?] = []
        var snapshots: [ToolCommandSnapshot?] = []
        var estimatedArchives: [Int64?] = Array(repeating: nil, count: items.count)
        var seenIDs: Set<String> = []
        var accepted: [(key: PathKey, id: String)] = []
        // One per plan, and none when no item is file-backed (apps and virtual items are checked elsewhere); execute takes its own.
        let inUseSnapshot = items.contains(where: Self.needsInUseCheck) ? validator.takeInUseSnapshot() : nil

        for item in items {
            if !seenIDs.insert(item.id).inserted {
                blockers.append([.duplicate])
                fingerprints.append(nil)
                appBundles.append(nil)
                snapshots.append(nil)
                continue
            }
            var b = validator.policyBlockers(item, action: action, options: options,
                                             userPolicy: policy, policyTrusted: trusted,
                                             keptPaths: keptNewest,
                                             minAgeDays: resolvedArchive.minAgeDays,
                                             keepNewest: resolvedArchive.keepNewest)
            if action == .compress, archiver == nil, !b.contains(.notCompressible) {
                b.append(.notCompressible)
            }
            let fast: (blockers: [CleanupBlocker], fingerprint: ItemFingerprint?)
            var bundle: AppBundleFingerprint?
            if case .trashApplication = item.cleanupMethod {
                let app = validator.appFastChecks(item, action: action, expected: nil)
                fast = (app.blockers, app.fingerprint)
                bundle = app.bundle
            } else if Self.isVirtualToolCommand(item) {
                fast = ([], nil)   // no file behind it: nothing to lstat
            } else {
                fast = validator.fastChecks(item, expected: nil)
            }
            if action == .compress, let archiver, archiver.isDatalessItem(at: item.path) {
                b.append(.datalessFile)
            }
            b = (b + fast.blockers + validator.inUseBlockers(item, snapshot: inUseSnapshot)).uniqued()
            if b.isEmpty {
                let key = PathCanonicalizer.key(item.path)
                if let other = accepted.first(where: { Self.overlaps($0.key, key) }) {
                    b.append(.nestedInAnotherItem(otherItemID: other.id))
                } else {
                    accepted.append((key, item.id))
                }
            }
            blockers.append(b)
            fingerprints.append(fast.fingerprint)
            appBundles.append(bundle)
            snapshots.append(nil)
        }

        // Slow re-size for the entries still unblocked, bounded sliding window.
        let pending = items.indices.filter { blockers[$0].isEmpty && !Self.isVirtualToolCommand(items[$0]) }
        let window = max(1, options.maxConcurrentChecks)
        let validator = self.validator
        let checked: [(Int, [CleanupBlocker])] = await withTaskGroup(of: (Int, [CleanupBlocker]).self) { group in
            var next = 0
            var out: [(Int, [CleanupBlocker])] = []
            func launch() {
                guard next < pending.count else { return }
                let index = pending[next]
                let item = items[index]
                next += 1
                group.addTask { (index, await validator.changeCheck(item)) }
            }
            for _ in 0..<min(window, pending.count) { launch() }
            while let result = await group.next() {
                out.append(result)
                launch()
            }
            return out
        }
        for (index, extra) in checked { blockers[index] += extra }

        // Tool commands: the allowlist check always runs; probes (one cache per plan) only for unblocked entries.
        if action != .compress, let performer = toolCommands {
            let probes = ToolProbeCache()
            for index in items.indices {
                guard case .toolCommand = items[index].cleanupMethod, blockers[index] != [.duplicate] else { continue }
                if blockers[index].isEmpty {
                    let check = await performer.planCheck(items[index], probes: probes)
                    blockers[index] = check.blockers
                    snapshots[index] = check.snapshot
                } else {
                    blockers[index] = (blockers[index] + performer.allowlistBlockers(items[index])).uniqued()
                }
            }
        }

        var survivorSets: [Int: DuplicateSurvivorSet] = [:]
        if action != .compress {
            await applyKeepOne(items: items, groups: duplicateGroups, blockers: &blockers, survivors: &survivorSets)
        }

        if action == .compress, let archiver {
            for index in items.indices where blockers[index].isEmpty {
                let item = items[index]
                estimatedArchives[index] = archiver.estimatedArchiveBytes(for: item.path, fallbackSize: item.sizeAllocated)
            }
        }

        let entries = items.indices.map {
            CleanupPlanEntry(item: items[$0], action: action, blockers: blockers[$0], fingerprint: fingerprints[$0],
                             survivors: survivorSets[$0], appBundle: appBundles[$0],
                             toolCommand: snapshots[$0], estimatedArchiveBytes: estimatedArchives[$0])
        }
        let plan = CleanupPlan(createdAt: now(), entries: entries)
        issued[plan.id] = Issued(plan: plan, monotonic: ContinuousClock.now)
        return plan
    }

    private static func needsInUseCheck(_ item: ScanItem) -> Bool {
        if case .trashApplication = item.cleanupMethod { return false }
        return !item.isVirtual
    }

    private static func isVirtualToolCommand(_ item: ScanItem) -> Bool {
        if case .toolCommand = item.cleanupMethod { return item.isVirtual }
        return false
    }

    private static func overlaps(_ a: PathKey, _ b: PathKey) -> Bool {
        let n = min(a.components.count, b.components.count)
        return Array(a.components.prefix(n)) == Array(b.components.prefix(n))
    }

    // MARK: Execute

    /// Executes an issued, unexpired plan exactly once. Throws before touching anything if the plan is
    /// unknown/used/expired or the audit log can't be opened. Otherwise never throws.
    public func execute(_ plan: CleanupPlan,
                        progress: (@Sendable (CleanupProgress) -> Void)? = nil) async throws -> CleanupReport {
        guard let entry0 = issued[plan.id] else {
            throw executed.contains(plan.id) ? CleanupError.planAlreadyExecuted : CleanupError.unknownPlan
        }
        // Only exactly what `plan()` returned (and the user confirmed) may run.
        // A plan that was edited after `plan()` burns its id: the genuine plan is refused too (re-plan).
        guard plan == entry0.plan else { issued[plan.id] = nil; throw CleanupError.planModified }
        if isExpired(entry0) { throw CleanupError.planExpired }
        issued[plan.id] = nil
        executed.insert(plan.id)

        await acquireRunSlot()
        defer { releaseRunSlot() }
        // The wait for the run slot can outlast the plan: re-check before anything is touched.
        if isExpired(entry0) { throw CleanupError.planExpired }

        do { try await auditLog.open() } catch { throw CleanupError.auditLogUnavailable("\(error)") }

        runInUse = nil
        defer { runInUse = nil }
        refreshGuard()
        userPolicy = userPolicySource()   // fresh: the plan may be minutes old
        policyTrusted = userPolicyTrustedSource()
        let startedAt = now()
        var results: [CleanupItemResult] = []
        var wasCancelled = false
        var auditFailure: String?
        var trashedKeys: Set<PathKey> = []
        let claimed = ClaimSet(paths: plan.entries.map(\.item.path))
        let total = plan.entries.count

        for (index, entry) in plan.entries.enumerated() {
            if wasCancelled || auditFailure != nil {
                results.append(result(entry, .notAttempted))
                continue
            }
            if Task.isCancelled {
                wasCancelled = true
                results.append(result(entry, .notAttempted))
                continue
            }
            let runResult = await run(entry, runID: plan.id, planItems: plan.entries.map(\.item),
                                      trashedKeys: trashedKeys, claimed: claimed)
            switch runResult.outcome {
            case .trashed, .deleted, .archived: trashedKeys.insert(PathCanonicalizer.key(entry.item.path))
            default: break
            }
            results.append(result(entry, runResult.outcome))
            if !runResult.wrotePerFileAudit {
                do {
                    try await auditLog.append(record(entry, runResult.outcome, runID: plan.id,
                                                     trashPath: runResult.trashPath, toolRun: runResult.toolRun,
                                                     archivePath: runResult.archivePath, sha256: runResult.sha256,
                                                     intentID: runResult.intentID))
                } catch {
                    auditFailure = "\(error)"
                }
            }
            progress?(CleanupProgress(done: index + 1, total: total, currentPath: entry.item.path))
        }
        await auditLog.close()
        return CleanupReport(planID: plan.id, startedAt: startedAt, finishedAt: now(), results: results,
                             wasCancelled: wasCancelled, auditFailure: auditFailure)
    }

    /// Expired by wall clock, by monotonic clock, or issued "in the future" (clock set back).
    private func isExpired(_ issued: Issued) -> Bool {
        let age = now().timeIntervalSince(issued.plan.createdAt)
        let monotonicAge = issued.monotonic.duration(to: ContinuousClock.now)
        let monotonicSeconds = Double(monotonicAge.components.seconds)
            + Double(monotonicAge.components.attoseconds) / 1e18
        return age < 0 || age > options.planLifetime || monotonicSeconds > options.planLifetime
    }

    /// Whether a run holds the slot and how many wait behind it (tests use it to order concurrent executes).
    var runSlotState: (held: Bool, queued: Int) { (isExecuting, waiters.count) }

    private func acquireRunSlot() async {
        if !isExecuting { isExecuting = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func releaseRunSlot() {
        if waiters.isEmpty { isExecuting = false } else { waiters.removeFirst().resume() }
    }

    private struct RunResult {
        let outcome: CleanupOutcome
        let trashPath: String?
        let toolRun: ToolRunRecord?
        let archivePath: String?
        let sha256: String?
        let intentID: UUID?
        let wrotePerFileAudit: Bool

        init(_ outcome: CleanupOutcome, trashPath: String? = nil, toolRun: ToolRunRecord? = nil,
             archivePath: String? = nil, sha256: String? = nil, intentID: UUID? = nil, wrotePerFileAudit: Bool = false) {
            self.outcome = outcome
            self.trashPath = trashPath
            self.toolRun = toolRun
            self.archivePath = archivePath
            self.sha256 = sha256
            self.intentID = intentID
            self.wrotePerFileAudit = wrotePerFileAudit
        }
    }

    private func run(_ entry: CleanupPlanEntry, runID: UUID, planItems: [ScanItem],
                     trashedKeys: Set<PathKey>, claimed: ClaimSet) async -> RunResult {
        if entry.action == .compress {
            return await runCompress(entry, runID: runID, planItems: planItems)
        }
        if case .toolCommand = entry.item.cleanupMethod {
            let (outcome, record) = await runToolCommand(entry)
            return RunResult(outcome, toolRun: record)
        }
        let (outcome, trashPath) = await runTrash(entry, trashedKeys: trashedKeys, claimed: claimed)
        return RunResult(outcome, trashPath: trashPath)
    }

    private func runCompress(_ entry: CleanupPlanEntry, runID: UUID, planItems: [ScanItem]) async -> RunResult {
        if !entry.blockers.isEmpty { return RunResult(.skipped(entry.blockers)) }
        guard let archiver else { return RunResult(.skipped([.notCompressible])) }
        let item = entry.item
        let resolvedArchive: (minAgeDays: Int, keepNewest: Int) = archiveSettings?()
            ?? (minAgeDays: options.archiveMinAgeDays, keepNewest: options.archiveKeepNewestPerProject)
        let keptNewest = LogArchivePolicy.keptNewestPaths(for: planItems, keepNewest: resolvedArchive.keepNewest)

        var blockers = validator.policyBlockers(item, action: .compress, options: options,
                                                userPolicy: userPolicy, policyTrusted: policyTrusted,
                                                keptPaths: keptNewest,
                                                minAgeDays: resolvedArchive.minAgeDays,
                                                keepNewest: resolvedArchive.keepNewest)
        blockers += await validator.changeCheck(item)
        blockers += validator.fastChecks(item, expected: entry.fingerprint).blockers
        blockers = blockers.uniqued()
        if !blockers.isEmpty { return RunResult(.skipped(blockers)) }

        let held = validator.inUseBlockers(item, snapshot: freshInUseSnapshot())
        if !held.isEmpty { return RunResult(.skipped(held)) }

        let r = await archiver.archiveItem(entry, runID: runID)
        return RunResult(r.outcome, archivePath: r.archivePath, sha256: r.sha256,
                         intentID: r.intentID, wrotePerFileAudit: r.wrotePerFileAudit)
    }

    /// Policy + (file targets) change and fast checks + the performer's fresh re-validation. Any blocker means the
    /// command is not run.
    private func runToolCommand(_ entry: CleanupPlanEntry) async -> (CleanupOutcome, ToolRunRecord?) {
        let item = entry.item
        let planned = ToolRunRecord(command: entry.toolCommand?.command, exitStatus: nil, durationMs: nil,
                                    stderrTail: nil, target: entry.toolCommand?.targetLabel)
        if !entry.blockers.isEmpty { return (.skipped(entry.blockers), planned) }
        var blockers = validator.policyBlockers(item, action: entry.action, options: options, userPolicy: userPolicy, policyTrusted: policyTrusted)
        if !item.isVirtual {
            blockers += await validator.changeCheck(item)
            blockers += validator.fastChecks(item, expected: entry.fingerprint).blockers
        }
        blockers = blockers.uniqued()
        if !blockers.isEmpty { return (.skipped(blockers), planned) }
        if !item.isVirtual {
            let inUse = validator.inUseBlockers(item, snapshot: freshInUseSnapshot())
            if !inUse.isEmpty { return (.skipped(inUse), planned) }
        }
        guard let toolCommands else { return (.skipped([.toolCommandUnavailable]), planned) }
        switch await toolCommands.execute(item, expected: entry.toolCommand) {
        case .blocked(let b, let record): return (.skipped(b), record)
        case .ran(let outcome, let record): return (outcome, record)
        }
    }

    private func runTrash(_ entry: CleanupPlanEntry, trashedKeys: Set<PathKey>, claimed: ClaimSet) async -> (CleanupOutcome, String?) {
        if !entry.blockers.isEmpty { return (.skipped(entry.blockers), nil) }
        let item = entry.item

        // Policy, then the keep-one gate, then slow checks, then fast checks: the window before the action is as short as possible.
        var blockers = validator.policyBlockers(item, action: entry.action, options: options, userPolicy: userPolicy, policyTrusted: policyTrusted)
        if let gate = await keepOneGate(entry, trashedKeys: trashedKeys, claimed: claimed) { return (.skipped([gate]), nil) }
        blockers += await validator.changeCheck(item)
        var bundleID: String?
        var pin: ParentPin?
        if case .trashApplication(let id) = item.cleanupMethod {
            // Apps are only ever moved to the Trash: there is no remover path, whatever the plan says.
            bundleID = id
            guard entry.action == .trash else { return (.skipped([.appBundleRefused(.permanentDelete)]), nil) }
            if entry.appBundle == nil { blockers.append(.identityChanged) }
            blockers += validator.appFastChecks(item, action: entry.action, expected: entry.appBundle,
                                                expectedGeneric: entry.fingerprint).blockers
        } else {
            // Pinned before the fast checks, re-verified right before the move (parent-swap TOCTOU).
            pin = validator.pinParent(of: item.path)
            if pin == nil {
                var pst = stat()
                let missingParent = lstat((item.path as NSString).deletingLastPathComponent, &pst) != 0 && (errno == ENOENT || errno == ENOTDIR)
                blockers.append(missingParent ? .missing : .symlinkInParentChain(resolvedParent: "(unresolvable)"))
            }
            blockers += validator.fastChecks(item, expected: entry.fingerprint).blockers
        }
        blockers = blockers.uniqued()
        if !blockers.isEmpty { return (.skipped(blockers), nil) }
        // Last gate before anything is removed: is a process holding it right now?
        let held = validator.inUseBlockers(item, snapshot: freshInUseSnapshot())
        if !held.isEmpty { return (.skipped(held), nil) }
        if let pin {
            let moved = validator.preMoveBlockers(item, pin: pin, expected: entry.fingerprint)
            if !moved.isEmpty { return (.skipped(moved), nil) }
        }

        // Move through the pinned parent's inode, not the parent's path (#157 M1: a swap after the checks above).
        // Fail closed (#237, #168): when the pinned parent cannot be addressed by inode (volfs unavailable, or the item no longer
        // matches), never fall back to the plain path, which a swap of the parent could redirect.
        let target: String
        if let pin {
            let resolve = volumeResolver ?? { $0.volumePath(for: $1, expected: $2) }
            guard let vol = resolve(pin, item.path, entry.fingerprint) else { return (.skipped([.identityChanged]), nil) }
            target = vol
        } else {
            target = item.path
        }
        switch entry.action {
        case .compress:
            return (.skipped([.notCompressible]), nil)
        case .trash:
            do {
                let resulting = try trash.trashItem(at: URL(fileURLWithPath: target))
                if let resulting, let expected = entry.fingerprint {
                    var st = stat()
                    if lstat(resulting.path, &st) != 0
                        || Int32(truncatingIfNeeded: st.st_dev) != expected.device || UInt64(st.st_ino) != expected.inode {
                        return (.failed("trashed item does not match the planned item (changed during cleanup)"),
                                resulting.path)
                    }
                }
                return (.trashed(trashPath: resulting?.path), resulting?.path)
            } catch {
                if let bundleID {
                    switch Self.posixCode(of: error) {
                    case EPERM: return (.skipped([.needsAppManagementPermission(bundleID: bundleID)]), nil)
                    case EACCES: return (.skipped([.requiresAdmin(bundleID: bundleID)]), nil)
                    default: break
                    }
                }
                return (.failed(error.localizedDescription), nil)
            }
        case .deletePermanently:
            do {
                try remover.removeItem(atPath: target)
                // Post-move check: the item must be gone, and the parent path must still be the pinned folder (a swap during
                // the removal would mean something else was deleted). It cannot be undone, so it is reported, not hidden.
                if let pin, let problem = validator.postRemovalProblem(item, pin: pin) {
                    return (.failed(problem), nil)
                }
                return (.deleted, nil)
            } catch {
                return (.failed(error.localizedDescription), nil)
            }
        }
    }

    /// The run's snapshot, replaced when it is older than ``inUseMaxAge``. nil when detection is not wired.
    private func freshInUseSnapshot() -> ItemValidator.InUseSnapshot? {
        if let s = runInUse, ContinuousClock.now - s.taken < Self.inUseMaxAge { return s }
        runInUse = validator.takeInUseSnapshot()
        return runInUse
    }

    /// The POSIX errno behind a Foundation error (`NSUnderlyingErrorKey` chain), if any.
    static func posixCode(of error: Error) -> Int32? {
        var current: NSError? = error as NSError
        var depth = 0
        while let e = current, depth < 5 {
            if e.domain == NSPOSIXErrorDomain { return Int32(truncatingIfNeeded: e.code) }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return nil
    }

    private func result(_ entry: CleanupPlanEntry, _ outcome: CleanupOutcome) -> CleanupItemResult {
        CleanupItemResult(itemID: entry.item.id, path: entry.item.path, bytes: entry.item.sizeAllocated,
                          action: entry.action, outcome: outcome, finishedAt: now())
    }

    private func record(_ entry: CleanupPlanEntry, _ outcome: CleanupOutcome, runID: UUID,
                        trashPath: String?, toolRun: ToolRunRecord? = nil,
                        archivePath: String? = nil, sha256: String? = nil, intentID: UUID? = nil) -> AuditRecord {
        var kind = "failed"
        var reasons: [String] = []
        var error: String?
        var path = trashPath
        var resolvedArchive = archivePath
        var bundleID: String?
        if case .trashApplication(let id) = entry.item.cleanupMethod { bundleID = id }
        switch outcome {
        case .trashed: kind = "trashed"
        case .deleted: kind = "deleted"
        case .archived(let p): kind = "archived"; resolvedArchive = p
        case .ranCommand: kind = "ran"
        case .skipped(let b): kind = "skipped"; reasons = b.map(\.auditReason)
        case .failed(let e): error = e
        case .notAttempted: break
        }
        if case .trashed(let p) = outcome { path = p }
        return AuditRecord(timestamp: now(), runID: runID, itemID: entry.item.id, path: entry.item.path,
                           bytes: entry.item.sizeAllocated, action: entry.action, result: kind,
                           trashPath: path, ruleID: entry.item.ruleID, tool: entry.item.tool,
                           reasons: reasons, error: error, bundleID: bundleID,
                           command: toolRun?.command, exitStatus: toolRun?.exitStatus, durationMs: toolRun?.durationMs,
                           stderrTail: toolRun?.stderrTail, toolTarget: toolRun?.target,
                           intentID: toolRun?.intentID ?? intentID,
                           archivePath: resolvedArchive, sha256: sha256)
    }
}
