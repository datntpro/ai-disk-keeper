using DiskKeeperCore.Model;

namespace DiskKeeperCore.Cleanup;

/// <summary>How a selection was formed. Enforces PLAN invariant 2 at the API (task requirement 5).</summary>
public enum SelectionMode
{
    /// <summary>Each item picked on its own. Any non-Keep item is allowed (Safe or Review).</summary>
    Individual,
    /// <summary>"Select all Safe". Only <see cref="ScanItem.IsBulkSelectable"/> items may run; Review is refused.</summary>
    Bulk,
}

/// <summary>One item in a plan, with the action, its blockers and the identity taken at plan time.</summary>
public sealed class CleanupPlanEntry
{
    public ScanItem Item { get; }
    public CleanupAction Action { get; }
    /// <summary>Empty ⇔ the item was executable at plan time (execute re-validates regardless).</summary>
    public IReadOnlyList<CleanupBlocker> Blockers { get; }
    /// <summary>null when blocked before the identity could be read.</summary>
    public ItemFingerprint? Fingerprint { get; }
    /// <summary>Identity of the item's parent directory at plan time; re-checked under a held pin right before the move (#211).</summary>
    public ItemFingerprint? ParentFingerprint { get; }

    public string Id => Item.Id;
    public bool IsExecutable => Blockers.Count == 0;

    public CleanupPlanEntry(ScanItem item, CleanupAction action, IReadOnlyList<CleanupBlocker> blockers, ItemFingerprint? fingerprint,
        ItemFingerprint? parentFingerprint = null)
    {
        ParentFingerprint = parentFingerprint;
        Item = item;
        Action = action;
        Blockers = blockers;
        Fingerprint = fingerprint;
    }

    /// <summary>A stable per-entry signature used for plan binding (see <see cref="CleanupPlan.Signature"/>).</summary>
    internal string Signature()
    {
        var fp = Fingerprint is { } f
            ? $"{(int)f.Kind}/{f.VolumeSerial}/{f.FileIndex}/{(f.HasIdentity ? 1 : 0)}"
            : "-";
        var pf = ParentFingerprint is { } p
            ? $"{(int)p.Kind}/{p.VolumeSerial}/{p.FileIndex}/{(p.HasIdentity ? 1 : 0)}"
            : "-";
        var reasons = string.Join(",", Blockers.Select(b => b.AuditReason));
        return $"{Id}\u0001{(int)Action}\u0001{fp}\u0001{pf}\u0001{reasons}";
    }
}

/// <summary>
/// A dry-run result: exactly what <c>execute</c> may act on. A plan is single-use and expires. Plan binding:
/// <c>execute</c> recomputes the <see cref="Signature"/> of the plan it is handed and refuses it if it does
/// not equal the signature of the plan <c>plan()</c> issued, so a caller cannot add, remove or edit entries
/// or clear a plan-time blocker. Port of the macOS <c>CleanupPlan</c>.
/// </summary>
public sealed class CleanupPlan
{
    public Guid Id { get; }
    public DateTimeOffset CreatedAt { get; }
    /// <summary>Input order; duplicates kept as blocked entries.</summary>
    public IReadOnlyList<CleanupPlanEntry> Entries { get; }

    public CleanupPlan(Guid id, DateTimeOffset createdAt, IReadOnlyList<CleanupPlanEntry> entries)
    {
        Id = id;
        CreatedAt = createdAt;
        Entries = entries;
    }

    public IReadOnlyList<CleanupPlanEntry> ExecutableEntries => Entries.Where(e => e.IsExecutable).ToList();
    /// <summary>Σ <see cref="ScanItem.SizeAllocated"/> over executable entries (an upper bound on bytes freed).</summary>
    public long ReclaimableBytes => ExecutableEntries.Sum(e => e.Item.SizeAllocated);
    public int BlockedCount => Entries.Count - ExecutableEntries.Count;

    /// <summary>Order-sensitive signature of the whole plan; the binding check compares this.</summary>
    public string Signature() => Id.ToString("N") + "\u0002" + string.Join("\u0002", Entries.Select(e => e.Signature()));
}

/// <summary>Knobs for a cleanup run.</summary>
public sealed class CleanupOptions
{
    /// <summary>A plan older than this (wall clock) is refused by <c>execute</c>.</summary>
    public TimeSpan PlanLifetime { get; init; } = TimeSpan.FromMinutes(15);
    public ChangeTolerance Tolerance { get; init; } = ChangeTolerance.Default;
    /// <summary>At most this many files are sampled inside a Safe directory for protected content.</summary>
    public int MaxProtectedContentScan { get; init; } = 20_000;
}

/// <summary>What happened to one item.</summary>
public abstract record CleanupOutcome
{
    /// <summary>Moved to the Recycle Bin. <see cref="RecycledPath"/> is the <c>$Recycle.Bin</c> location when known.</summary>
    public sealed record Trashed(string? RecycledPath) : CleanupOutcome;
    public sealed record Skipped(IReadOnlyList<CleanupBlocker> Blockers) : CleanupOutcome;
    public sealed record Failed(string Error) : CleanupOutcome;
    /// <summary>Cancelled, or stopped after an audit-log failure.</summary>
    public sealed record NotAttempted : CleanupOutcome;

    public string Kind => this switch
    {
        Trashed => "trashed",
        Skipped => "skipped",
        Failed => "failed",
        NotAttempted => "notAttempted",
        _ => "unknown",
    };
}

public sealed record CleanupItemResult(
    string ItemId, string Path, long Bytes, CleanupAction Action, CleanupOutcome Outcome, DateTimeOffset FinishedAt);

public sealed class CleanupReport
{
    public Guid PlanId { get; }
    public DateTimeOffset StartedAt { get; }
    public DateTimeOffset FinishedAt { get; }
    public IReadOnlyList<CleanupItemResult> Results { get; }
    public bool WasCancelled { get; }
    /// <summary>Set if an audit-log write stopped the run.</summary>
    public string? AuditFailure { get; }

    public CleanupReport(Guid planId, DateTimeOffset startedAt, DateTimeOffset finishedAt,
        IReadOnlyList<CleanupItemResult> results, bool wasCancelled, string? auditFailure)
    {
        PlanId = planId;
        StartedAt = startedAt;
        FinishedAt = finishedAt;
        Results = results;
        WasCancelled = wasCancelled;
        AuditFailure = auditFailure;
    }

    public IReadOnlyList<CleanupItemResult> Trashed =>
        Results.Where(r => r.Outcome is CleanupOutcome.Trashed).ToList();

    /// <summary>Σ bytes of trashed items. An upper bound: hardlinks and shared storage may free less.</summary>
    public long FreedBytes => Trashed.Sum(r => r.Bytes);
}

public sealed record CleanupProgress(int Done, int Total, string? CurrentPath);

/// <summary>Why <c>execute</c> refused a plan before touching anything.</summary>
public enum CleanupErrorKind
{
    UnknownPlan,
    PlanAlreadyExecuted,
    PlanExpired,
    /// <summary>The plan handed to <c>execute</c> differs from the one <c>plan()</c> returned.</summary>
    PlanModified,
    AuditLogUnavailable,
}

public sealed class CleanupException : Exception
{
    public CleanupErrorKind Kind { get; }
    public CleanupException(CleanupErrorKind kind, string? message = null) : base(message ?? kind.ToString()) => Kind = kind;
}
