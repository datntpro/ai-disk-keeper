using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// The live (non-git) facts the worktree Safe gate reads: which processes hold the tree, whether this app is
/// running inside it, and how long it has been idle. Every unknown fails closed (the classifier treats it as
/// "not Safe"). Port of the macOS worktree process/idle checks (<c>noProcess</c>, <c>idle</c>), re-shaped to
/// the Windows Restart Manager, which reports open-file holders rather than a process working directory.
/// </summary>
public readonly record struct WorktreeRuntime
{
    /// <summary>
    /// Processes of the current user holding a file inside the worktree. An empty list means nothing holds it;
    /// null means the probe could not read holders at all (fail closed).
    /// </summary>
    public IReadOnlyList<ProcessHold>? Holders { get; init; }

    /// <summary>true when this app's own working directory is inside the worktree: never Safe to remove.</summary>
    public bool ContainsOwnWorkingDir { get; init; }

    /// <summary>Newest modification time seen under the worktree; null = unknown (idle cannot be proven, fail closed).</summary>
    public DateTimeOffset? LastActivity { get; init; }

    /// <summary>The scan clock, used with <see cref="IdleThreshold"/> to decide idle.</summary>
    public DateTimeOffset Now { get; init; }

    /// <summary>A worktree is idle only when <see cref="LastActivity"/> is at least this far before <see cref="Now"/>.</summary>
    public TimeSpan IdleThreshold { get; init; }

    /// <summary>A runtime with nothing known: used when no probe ran. Everything fails closed.</summary>
    public static WorktreeRuntime Unknown(DateTimeOffset now, TimeSpan idleThreshold)
        => new() { Holders = null, ContainsOwnWorkingDir = false, LastActivity = null, Now = now, IdleThreshold = idleThreshold };
}
