namespace DiskKeeperCore.Git;

/// <summary>
/// One entry of <c>git worktree list --porcelain</c>. Pure data. Paths are as git printed them (absolute,
/// native separators). Port of the macOS <c>GitWorktreeEntry</c>, trimmed to the fields the Windows v3
/// worktree scanner reads.
/// </summary>
public sealed record GitWorktreeEntry
{
    public required string Path { get; init; }
    public string? Head { get; init; }
    /// <summary>Full refname, e.g. <c>refs/heads/feature</c>; null when detached or bare.</summary>
    public string? Branch { get; init; }
    public bool IsDetached { get; init; }
    public bool IsBare { get; init; }
    public bool IsLocked { get; init; }
    public string? LockReason { get; init; }
    public bool IsPrunable { get; init; }
    /// <summary>The first entry of the list: the main working tree (or the bare repository).</summary>
    public bool IsMain { get; init; }
}
