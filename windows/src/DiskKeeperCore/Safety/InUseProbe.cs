namespace DiskKeeperCore.Safety;

/// <summary>A process of the current user that keeps a scan item busy (an open file, a mapped file, its image).</summary>
public readonly record struct ProcessHold(int Pid, string Name);

/// <summary>
/// Which of a set of item paths a process currently holds. <see cref="Readable"/> is false when the check
/// could not be performed at all; callers then add one "unknown" warning and mark nothing (at scan time the
/// app stays optimistic; the fail-closed block lives at cleanup time, which v3b does not have yet).
/// </summary>
public sealed class InUseSnapshot
{
    public bool Readable { get; }

    /// <summary>Item path (exactly as supplied) to the process holding it. Only held paths appear.</summary>
    public IReadOnlyDictionary<string, ProcessHold> Holders { get; }

    /// <summary>
    /// Paths the probe could not check (a Restart Manager error, an unreadable directory). A path listed here
    /// is "unknown", never "not in use": cleanup blocks it (fail closed, #212).
    /// </summary>
    public IReadOnlySet<string> Unknown { get; }

    public InUseSnapshot(bool readable, IReadOnlyDictionary<string, ProcessHold> holders,
        IReadOnlySet<string>? unknown = null)
    {
        Readable = readable;
        Holders = holders;
        Unknown = unknown ?? new HashSet<string>(StringComparer.Ordinal);
    }

    public static readonly InUseSnapshot Unreadable =
        new(false, new Dictionary<string, ProcessHold>(StringComparer.Ordinal));

    public static InUseSnapshot FromHolders(IReadOnlyDictionary<string, ProcessHold> holders)
        => new(true, holders);

    public static InUseSnapshot FromHolders(IReadOnlyDictionary<string, ProcessHold> holders, IReadOnlySet<string> unknown)
        => new(true, holders, unknown);
}

/// <summary>
/// Reads, read-only, which item paths a process of the current user is using. Implementations never write,
/// never run a child process and need no elevation. Tests inject a fake; the live source is
/// <see cref="RestartManagerInUseProbe"/>. Port of the macOS <c>ProcessUsageSource</c>, re-shaped to the
/// resource-oriented Windows Restart Manager.
/// </summary>
public interface IInUseProbe
{
    InUseSnapshot Probe(IReadOnlyList<string> paths, CancellationToken ct);
}
