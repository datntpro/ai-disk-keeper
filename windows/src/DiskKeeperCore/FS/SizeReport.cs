using DiskKeeperCore.Model;

namespace DiskKeeperCore.FS;

/// <summary>
/// The outcome of sizing one path. Pure data. Port of the macOS <c>SizeReport</c>, trimmed to what the
/// read-only Windows scan needs (no APFS clone/private-bytes fields; those arrive with the Windows
/// reclaimable-space work).
/// </summary>
public sealed class SizeReport
{
    /// <summary>Bytes on disk (size on disk): what we show and sum. Hardlinks counted once per call.</summary>
    public long AllocatedBytes { get; init; }
    /// <summary>Apparent size (sum of file lengths). Placeholder/cloud-only files contribute metadata length only.</summary>
    public long LogicalBytes { get; init; }
    /// <summary>Regular files counted (directories and skipped reparse points excluded).</summary>
    public int FileCount { get; init; }
    /// <summary>Newest last-write time seen in the tree, or null when empty.</summary>
    public DateTimeOffset? NewestModification { get; init; }
    /// <summary>False when a permission/IO error stopped part of the walk: sizes are a lower bound.</summary>
    public bool IsComplete { get; init; } = true;
    /// <summary>Kind of the root: file, directory, or a reparse point we did not follow.</summary>
    public SizeRootKind RootKind { get; init; }
    /// <summary>Flags to copy onto the resulting <see cref="ScanItem"/>.</summary>
    public IReadOnlySet<ItemFlag> Flags { get; init; } = new HashSet<ItemFlag>();

    public static readonly SizeReport Empty = new();
}

public enum SizeRootKind
{
    File,
    Directory,
    /// <summary>The root itself is a symlink / junction / mount point: not followed, size reported as 0.</summary>
    ReparsePoint,
}
