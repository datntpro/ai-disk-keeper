using DiskKeeperCore.FS;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Cleanup;

/// <summary>
/// Turns a user-confirmed selection into Recycle Bin moves and an audit log. The only code in the Windows
/// build that mutates the filesystem. See docs/cleanup-windows.md. Port of the macOS <c>CleanupEngine</c>,
/// Trash-only for v5b.
///
/// <para><b>Flow.</b> <see cref="Plan"/> is a dry run: it changes nothing, assigns each item an action, its
/// blockers and an identity fingerprint, and records the plan as issued. <see cref="Execute"/> runs an
/// issued, unexpired plan exactly once, re-validating every executable item immediately before the move.</para>
///
/// <para><b>Plan binding.</b> <c>Execute</c> recomputes the plan's signature and refuses it (<c>PlanModified</c>)
/// unless it equals the one <c>Plan</c> issued, so a caller cannot add, drop or edit entries or clear a
/// plan-time blocker. <b>Serialized:</b> only one <c>Execute</c> runs at a time (shared audit log). Per-item
/// failures never abort the batch; cancellation is honoured between items, never mid-item.</para>
/// </summary>
public sealed class CleanupEngine
{
    private readonly ItemValidator _validator;
    private readonly AuditLog _auditLog;
    private readonly ITrashAdapter _trash;
    private readonly IInUseProbe _inUseProbe;
    private readonly IFileProbe _fileProbe;
    private readonly IParentPinner _pinner;
    private readonly CleanupOptions _options;
    private readonly Func<DateTimeOffset> _now;

    private readonly object _issueLock = new();
    private readonly Dictionary<Guid, Issued> _issued = new();
    private readonly HashSet<Guid> _executed = new();
    private readonly SemaphoreSlim _runLock = new(1, 1);

    private readonly record struct Issued(CleanupPlan Plan, string Signature);

    public CleanupEngine(ProtectedPaths guard, IPathResolver resolver, AuditLog auditLog,
        ITrashAdapter trash, IInUseProbe inUseProbe, IFileProbe? fileProbe = null,
        CleanupOptions? options = null, Func<DateTimeOffset>? now = null, IParentPinner? parentPinner = null)
    {
        _options = options ?? new CleanupOptions();
        _fileProbe = fileProbe ?? NullFileProbe.Instance;
        _pinner = parentPinner ?? NullParentPinner.Instance;
        _validator = new ItemValidator(guard, resolver, fileProbe ?? NullFileProbe.Instance,
            _options.Tolerance, _options.MaxProtectedContentScan);
        _auditLog = auditLog;
        _trash = trash;
        _inUseProbe = inUseProbe;
        _now = now ?? (() => DateTimeOffset.Now);
    }

    /// <summary>Wires the live Windows implementations (real guard, Recycle Bin, Restart Manager, Win32 probes).</summary>
    public static CleanupEngine CreateDefault(WindowsEnvironment env,
        IEnumerable<string>? extraProtects = null, CleanupOptions? options = null)
    {
        var resolver = Win32PathResolver.Instance;
        var guard = new ProtectedPaths(env, extraProtects, resolver);
        var auditLog = new AuditLog(AuditLog.DefaultPath(env));
        return new CleanupEngine(guard, resolver, auditLog, RecycleBinTrashAdapter.Instance,
            RestartManagerInUseProbe.Instance, WindowsFileProbe.Default, options, null, WindowsParentPinner.Default);
    }

    /// <summary>
    /// <see cref="CreateDefault"/> whose guard also carries the protect patterns of the rule files in
    /// <paramref name="rulesDirectory"/> (e.g. <c>.credentials.json</c>), as the scan guard does. Without them the
    /// cleanup guard would lack rule-file protects (#213 L4).
    /// </summary>
    public static CleanupEngine CreateWithRuleProtects(WindowsEnvironment env, string rulesDirectory,
        CleanupOptions? options = null)
    {
        var loaded = new Rules.RuleLoader(env, new ProtectedPaths(env, resolver: Win32PathResolver.Instance))
            .LoadDirectory(rulesDirectory);
        return CreateDefault(env, loaded.ProtectPatterns, options);
    }

    // MARK: Plan (dry run)

    /// <summary>
    /// Dry run. Never mutates anything. Each item gets its blockers and (for a file item) an identity
    /// fingerprint; a duplicate item id, a bulk-mode violation (Review in a bulk selection), or an overlap
    /// with an earlier executable item is blocked here.
    /// </summary>
    public CleanupPlan Plan(IReadOnlyList<ScanItem> items, SelectionMode mode = SelectionMode.Individual,
        CancellationToken ct = default, IReadOnlySet<string>? bulkIds = null)
    {
        var inUse = TakeInUseSnapshot(items, ct);
        var entries = new List<CleanupPlanEntry>(items.Count);
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var accepted = new List<(IReadOnlyList<string> Key, string Id)>();

        foreach (var item in items)
        {
            if (!seen.Add(item.Id))
            {
                entries.Add(new CleanupPlanEntry(item, CleanupAction.Trash, new[] { CleanupBlocker.Duplicate }, null));
                continue;
            }

            var blockers = new List<CleanupBlocker>();
            blockers.AddRange(_validator.PolicyBlockers(item));
            // A mixed selection (hand ticks + "Select all Safe") still gates the bulk subset item by item (#235).
            var itemMode = bulkIds is not null && bulkIds.Contains(item.Id) ? SelectionMode.Bulk : mode;
            if (_validator.BulkBlocker(item, itemMode) is { } bulk) blockers.Add(bulk);

            ItemFingerprint? fingerprint = null;
            ItemFingerprint? parentFingerprint = null;
            if (!item.IsVirtual)
            {
                string parentPath = ItemValidator.ParentOf(item.Path);
                if (parentPath.Length > 0)
                {
                    using var pin = _pinner.Pin(parentPath);
                    if (pin is null) blockers.Add(CleanupBlocker.ParentChanged("unpinnable"));
                    else parentFingerprint = pin.Fingerprint;
                }
                var (fast, fp) = _validator.FastChecks(item, expected: null);
                fingerprint = fp;
                blockers.AddRange(fast);
                blockers.AddRange(_validator.ChangeCheck(item, ct));
                blockers.AddRange(_validator.InUseBlockers(item, inUse));
            }

            blockers = Dedupe(blockers);

            if (blockers.Count == 0 && !item.IsVirtual)
            {
                var key = WindowsPath.KeyComponents(item.Path);
                var other = accepted.FirstOrDefault(a => Overlaps(a.Key, key));
                if (other.Id is not null) blockers.Add(CleanupBlocker.NestedInAnotherItem(other.Id));
                else accepted.Add((key, item.Id));
            }

            entries.Add(new CleanupPlanEntry(item, CleanupAction.Trash, blockers, fingerprint, parentFingerprint));
        }

        var plan = new CleanupPlan(Guid.NewGuid(), _now(), entries);
        lock (_issueLock) _issued[plan.Id] = new Issued(plan, plan.Signature());
        return plan;
    }

    // MARK: Execute

    /// <summary>
    /// Executes an issued, unexpired plan exactly once. Throws <see cref="CleanupException"/> before touching
    /// anything if the plan is unknown, already executed, expired, modified, or the audit log cannot be
    /// opened. Every executable entry is re-validated against a fresh view of the disk immediately before its
    /// move; a failed item is skipped, never silently aborting the batch.
    /// </summary>
    public CleanupReport Execute(CleanupPlan plan, Action<CleanupProgress>? progress = null, CancellationToken ct = default)
    {
        Issued issued;
        lock (_issueLock)
        {
            if (!_issued.TryGetValue(plan.Id, out issued))
                throw new CleanupException(_executed.Contains(plan.Id)
                    ? CleanupErrorKind.PlanAlreadyExecuted : CleanupErrorKind.UnknownPlan);
            if (plan.Signature() != issued.Signature)
            {
                _issued.Remove(plan.Id);
                throw new CleanupException(CleanupErrorKind.PlanModified);
            }
            if (IsExpired(issued.Plan)) throw new CleanupException(CleanupErrorKind.PlanExpired);
            _issued.Remove(plan.Id);
            _executed.Add(plan.Id);
        }

        _runLock.Wait(ct);
        try
        {
            // The wait for the run slot can outlast the plan: re-check before anything is touched.
            if (IsExpired(issued.Plan)) throw new CleanupException(CleanupErrorKind.PlanExpired);
            try { _auditLog.Open(); }
            catch (AuditLogException ex) { throw new CleanupException(CleanupErrorKind.AuditLogUnavailable, ex.Message); }
            try { return RunPlan(issued.Plan, progress, ct); }
            finally { _auditLog.Close(); }
        }
        finally { _runLock.Release(); }
    }

    private CleanupReport RunPlan(CleanupPlan plan, Action<CleanupProgress>? progress, CancellationToken ct)
    {
        var startedAt = _now();
        var results = new List<CleanupItemResult>(plan.Entries.Count);
        bool wasCancelled = false;
        string? auditFailure = null;
        int total = plan.Entries.Count;

        for (int i = 0; i < plan.Entries.Count; i++)
        {
            var entry = plan.Entries[i];
            CleanupOutcome outcome;
            if (wasCancelled || auditFailure is not null)
            {
                outcome = new CleanupOutcome.NotAttempted();
            }
            else if (ct.IsCancellationRequested)
            {
                wasCancelled = true;
                outcome = new CleanupOutcome.NotAttempted();
            }
            else
            {
                outcome = RunEntry(entry, ct);
            }

            results.Add(new CleanupItemResult(entry.Item.Id, entry.Item.Path, entry.Item.SizeAllocated,
                entry.Action, outcome, _now()));

            if (outcome is not CleanupOutcome.NotAttempted)
            {
                try { _auditLog.Append(BuildRecord(plan.Id, entry, outcome)); }
                catch (AuditLogException ex) { auditFailure = ex.Message; }
            }

            progress?.Invoke(new CleanupProgress(i + 1, total, entry.Item.Path));
        }

        return new CleanupReport(plan.Id, startedAt, _now(), results, wasCancelled, auditFailure);
    }

    /// <summary>
    /// Re-validates one executable entry, then moves it to the Recycle Bin. A blocked entry is skipped as-is.
    /// The parent directory is pinned (held open, no delete-sharing) for the whole validate-and-move, its
    /// identity is checked against the plan, the in-use probe runs for this item alone right before the move
    /// (#212), and the moved item's identity is verified afterwards (#211).
    /// </summary>
    private CleanupOutcome RunEntry(CleanupPlanEntry entry, CancellationToken ct)
    {
        if (!entry.IsExecutable) return new CleanupOutcome.Skipped(entry.Blockers);

        var item = entry.Item;
        ParentPin? pin = null;
        try
        {
            var blockers = new List<CleanupBlocker>();
            if (!item.IsVirtual)
            {
                string parentPath = ItemValidator.ParentOf(item.Path);
                if (parentPath.Length > 0)
                {
                    pin = _pinner.Pin(parentPath);
                    if (pin is null) return new CleanupOutcome.Skipped(new[] { CleanupBlocker.ParentChanged("unpinnable") });
                    if (ParentIdentityDiffers(entry.ParentFingerprint, pin.Fingerprint))
                        return new CleanupOutcome.Skipped(new[] { CleanupBlocker.ParentChanged("identity changed") });
                }
            }

            // Re-validate immediately before the move: tier/method, then protected/exists/reparse/identity/parent,
            // then changed-since-scan, then in-use. Any blocker means this item is skipped (never aborts the batch).
            blockers.AddRange(_validator.PolicyBlockers(item));
            if (!item.IsVirtual)
            {
                var (fast, _) = _validator.FastChecks(item, expected: entry.Fingerprint);
                blockers.AddRange(fast);
                blockers.AddRange(_validator.ChangeCheck(item, ct));
                if (blockers.Count == 0)
                {
                    // Last gate: probe this item alone, right before its move. Unknown is blocked.
                    blockers.AddRange(_validator.InUseBlockers(item, ProbeOne(item.Path, ct)));
                    // The slow checks above took time: confirm the parent is still the pinned one.
                    if (blockers.Count == 0 && pin is not null && ItemValidator.ParentOf(item.Path).Length > 0)
                    {
                        var (again, _) = _validator.FastChecks(item, expected: entry.Fingerprint);
                        blockers.AddRange(again);
                    }
                }
            }
            blockers = Dedupe(blockers);
            if (blockers.Count > 0) return new CleanupOutcome.Skipped(blockers);

            // Holding the parent does not stop an ANCESTOR being renamed/replaced: confirm the pinned directory
            // still lives where the plan says, right before the move.
            if (pin is { CanVerifyPath: true } && ItemValidator.ParentOf(item.Path) is { Length: > 0 } expectedParent)
            {
                var now = pin.CurrentPath();
                if (now is null) // the lookup failed: unverifiable, so refuse (fail closed)
                    return new CleanupOutcome.Skipped(new[] { CleanupBlocker.ParentChanged("parent changed / unverifiable") });
                if (!WindowsPath.KeyComponents(now).SequenceEqual(WindowsPath.KeyComponents(expectedParent)))
                    return new CleanupOutcome.Skipped(new[] { CleanupBlocker.ParentChanged("an ancestor was renamed or replaced") });
            }

            var result = _trash.TrashToRecycleBin(item.Path);
            if (result.Unsupported)
                return new CleanupOutcome.Skipped(new[] { result.Error is { Length: > 0 } why
                    ? CleanupBlocker.TrashUnsupportedBecause(why) : CleanupBlocker.TrashUnsupported });
            if (!result.Success) return new CleanupOutcome.Failed(result.Error ?? "unknown error");

            // Never record "trashed" unless the item is confirmed in the bin (#214).
            if (string.IsNullOrEmpty(result.RecycledPath))
                return new CleanupOutcome.Failed("The Recycle Bin did not confirm where the item went, so it is not recorded as moved to the Recycle Bin.");

            // Post-move identity (#211): what landed in the bin must be the item that was planned.
            if (entry.Fingerprint is { HasIdentity: true } expected)
            {
                var landed = _fileProbe.Identity(result.RecycledPath);
                if (landed is not { } l || l.VolumeSerial != expected.VolumeSerial || l.FileIndex != expected.FileIndex)
                    return new CleanupOutcome.Failed(
                        $"The item in the Recycle Bin ({result.RecycledPath}) is not the one that was planned; restore it from the Recycle Bin and rescan.");
            }
            return new CleanupOutcome.Trashed(result.RecycledPath);
        }
        finally { pin?.Dispose(); }
    }

    private static bool ParentIdentityDiffers(ItemFingerprint? planned, ItemFingerprint now)
    {
        if (planned is not { HasIdentity: true } p) return false; // nothing recorded to compare against
        return !now.HasIdentity || p.VolumeSerial != now.VolumeSerial || p.FileIndex != now.FileIndex;
    }

    /// <summary>One item's own in-use reading. A probe that throws is "unknown", never "free".</summary>
    private InUseSnapshot ProbeOne(string path, CancellationToken ct)
    {
        try { return _inUseProbe.Probe(new[] { path }, ct); }
        catch (OperationCanceledException) { throw; }
        catch { return InUseSnapshot.Unreadable; }
    }

    private AuditRecord BuildRecord(Guid runId, CleanupPlanEntry entry, CleanupOutcome outcome)
    {
        string result = outcome.Kind;
        string? recycledPath = (outcome as CleanupOutcome.Trashed)?.RecycledPath;
        string? error = (outcome as CleanupOutcome.Failed)?.Error;
        var reasons = outcome is CleanupOutcome.Skipped s ? s.Blockers.Select(b => b.AuditReason).ToList() : new List<string>();
        return new AuditRecord
        {
            Timestamp = _now(),
            RunId = runId,
            ItemId = entry.Item.Id,
            Path = entry.Item.Path,
            Bytes = entry.Item.SizeAllocated,
            Action = entry.Action,
            Method = "recycleBin",
            Result = result,
            RecycledPath = recycledPath,
            RuleId = entry.Item.RuleId,
            Tool = entry.Item.Tool,
            Reasons = reasons,
            Error = error,
        };
    }

    // MARK: Helpers

    private InUseSnapshot TakeInUseSnapshot(IReadOnlyList<ScanItem> items, CancellationToken ct)
    {
        var paths = items.Where(i => !i.IsVirtual).Select(i => i.Path).Distinct(StringComparer.Ordinal).ToList();
        if (paths.Count == 0)
            return InUseSnapshot.FromHolders(new Dictionary<string, ProcessHold>(StringComparer.Ordinal));
        return _inUseProbe.Probe(paths, ct);
    }

    private bool IsExpired(CleanupPlan plan)
    {
        var age = _now() - plan.CreatedAt;
        return age < TimeSpan.Zero || age > _options.PlanLifetime;
    }

    private static List<CleanupBlocker> Dedupe(List<CleanupBlocker> blockers)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var outList = new List<CleanupBlocker>(blockers.Count);
        foreach (var b in blockers)
            if (seen.Add(b.AuditReason)) outList.Add(b);
        return outList;
    }

    /// <summary>Two paths overlap if one is a prefix of the other (component-wise, case-folded).</summary>
    private static bool Overlaps(IReadOnlyList<string> a, IReadOnlyList<string> b)
    {
        int n = Math.Min(a.Count, b.Count);
        for (int i = 0; i < n; i++)
            if (!string.Equals(a[i], b[i], StringComparison.Ordinal)) return false;
        return true;
    }
}
