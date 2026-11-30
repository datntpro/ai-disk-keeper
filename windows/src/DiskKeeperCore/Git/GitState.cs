namespace DiskKeeperCore.Git;

/// <summary>
/// The facts the Windows v3 worktree classifier reads about one working tree. Every field is "what git told
/// us"; <c>null</c> means a probe did not run or could not be answered, and the classifier treats unknown as
/// NOT safe (fail closed). This is a deliberately small subset of the macOS <c>GitState</c> (PLAN §2.4):
/// enough to decide merged + clean + no stash + no unpushed + no precious ignored file, not the full
/// submodule / hidden analysis.
/// shortcut: submodules and assume-unchanged/skip-worktree entries are not probed here; add them when the
/// Windows cleanup path lands and needs the extra safety checks.
/// </summary>
public sealed record GitState
{
    public enum HeadKind { Branch, Detached, Unborn }

    /// <summary>Working tree as passed in (lexical).</summary>
    public required string Path { get; init; }

    public HeadKind Head { get; init; }
    /// <summary>Short branch name when <see cref="Head"/> is Branch/Unborn; null when detached.</summary>
    public string? BranchName { get; init; }

    /// <summary>true = clean, false = dirty, null = could not read <c>status</c>.</summary>
    public bool? IsClean { get; init; }
    /// <summary>Count of porcelain status lines (lower bound of changed paths). 0 when clean.</summary>
    public int DirtyCount { get; init; }

    /// <summary>Repo-wide stash entry count (<c>refs/stash</c>); null when it could not be read.</summary>
    public int? StashCount { get; init; }

    /// <summary>Commits on HEAD that are on no remote (<c>rev-list --count HEAD --not --remotes</c>); null = unknown.</summary>
    public int? CommitsNotOnAnyRemote { get; init; }

    /// <summary>Resolved default-branch ref used for the merged check, e.g. <c>refs/remotes/origin/main</c>; null = none found.</summary>
    public string? DefaultBranchRef { get; init; }

    /// <summary>true = HEAD is an ancestor of the default branch, false = not merged, null = could not decide.</summary>
    public bool? IsMergedIntoDefault { get; init; }

    /// <summary>
    /// true = the worktree holds no precious (credential/secret/agent-config) ignored file, false = at least one
    /// was found, null = the ignored list could not be read or was truncated (fail closed). A precious ignored
    /// file is content git would not restore after the worktree is removed.
    /// </summary>
    public bool? NoPreciousIgnored { get; init; }

    /// <summary>One precious ignored file name (basename) when <see cref="NoPreciousIgnored"/> is false; null otherwise.</summary>
    public string? PreciousIgnoredExample { get; init; }

    /// <summary>Raw git error text when a probe failed catastrophically (never shown to the user verbatim).</summary>
    public string? Error { get; init; }
}
