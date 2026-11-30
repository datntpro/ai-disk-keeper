using DiskKeeperCore.Git;
using DiskKeeperCore.Model;

namespace DiskKeeperCore.Scan;

/// <summary>Outcome of classifying one linked worktree: a tier plus a human explanation of the verdict.</summary>
public readonly record struct WorktreeVerdict(RiskTier Tier, string Explanation);

/// <summary>
/// Pure decision for a LINKED worktree. It is <see cref="RiskTier.Safe"/> only when ALL of these hold: git
/// proves it is merged into the remote default branch, the working tree is clean, there is no stash, no commit
/// is on no remote, no precious (credential/secret) file is ignored there, no process of the user holds it,
/// this app is not running inside it, and it has been idle at least the configured threshold. Anything that
/// fails OR is unknown is <see cref="RiskTier.Review"/> with a reason — never Safe (fail closed, invariant 2/4).
/// This is the authoritative gate before any future delete path; it does not rely on a separate adjuster. The
/// main checkout is never fed here; the scanner lists it as context only, so <c>notMain</c> is structural.
/// </summary>
public static class WorktreeClassifier
{
    /// <summary>How long a worktree must have been untouched before it counts as idle, unless a caller overrides it.</summary>
    public static readonly TimeSpan DefaultIdleThreshold = TimeSpan.FromHours(24);

    public static WorktreeVerdict Classify(GitState git, WorktreeRuntime runtime)
    {
        if (git.Error is not null)
            return new WorktreeVerdict(RiskTier.Review, "Not safe to remove: could not read git state.");

        if (git.Head == GitState.HeadKind.Unborn)
            return new WorktreeVerdict(RiskTier.Review, "Not safe to remove: branch has no commits yet.");

        var reasons = new List<string>();

        switch (git.IsClean)
        {
            case false: reasons.Add($"{git.DirtyCount} uncommitted change{(git.DirtyCount == 1 ? "" : "s")}"); break;
            case null: reasons.Add("working-tree state unknown"); break;
        }

        switch (git.StashCount)
        {
            case > 0: reasons.Add($"{git.StashCount} stash entr{(git.StashCount == 1 ? "y" : "ies")}"); break;
            case null: reasons.Add("stash state unknown"); break;
        }

        switch (git.CommitsNotOnAnyRemote)
        {
            case > 0: reasons.Add($"{git.CommitsNotOnAnyRemote} commit{(git.CommitsNotOnAnyRemote == 1 ? "" : "s")} on no remote"); break;
            case null: reasons.Add("unpushed-commit state unknown"); break;
        }

        if (git.DefaultBranchRef is null)
            reasons.Add("no remote default branch to compare against");
        else
            switch (git.IsMergedIntoDefault)
            {
                case false: reasons.Add($"not merged into {ShortRef(git.DefaultBranchRef)}"); break;
                case null: reasons.Add("merge state unknown"); break;
            }

        switch (git.NoPreciousIgnored)
        {
            case false:
                reasons.Add(git.PreciousIgnoredExample is { Length: > 0 } ex
                    ? $"ignored file holds a secret ({ex})"
                    : "ignored file holds a secret");
                break;
            case null: reasons.Add("ignored-file state unknown"); break;
        }

        // Process / this-app-is-here: a tree someone is working in is never Safe.
        if (runtime.ContainsOwnWorkingDir)
            reasons.Add("this app is running here");
        else
            switch (runtime.Holders)
            {
                case null: reasons.Add("running-process state unknown"); break;
                case { Count: > 0 } h: reasons.Add($"{h.Count} process{(h.Count == 1 ? "" : "es")} using files here"); break;
            }

        // Idle: must be untouched for at least the threshold.
        if (runtime.LastActivity is not DateTimeOffset last)
            reasons.Add("last-activity time unknown");
        else if (runtime.Now - last < runtime.IdleThreshold)
            reasons.Add("recent activity");

        if (reasons.Count == 0)
            return new WorktreeVerdict(RiskTier.Safe,
                $"Merged into {ShortRef(git.DefaultBranchRef!)}, clean, no stashes, all commits pushed, no secrets, not in use, idle.");

        return new WorktreeVerdict(RiskTier.Review, "Not safe to remove: " + string.Join("; ", reasons) + ".");
    }

    /// <summary><c>refs/remotes/origin/main</c> → <c>origin/main</c>; <c>refs/heads/x</c> → <c>x</c>.</summary>
    public static string ShortRef(string reference)
    {
        foreach (var prefix in new[] { "refs/remotes/", "refs/heads/" })
            if (reference.StartsWith(prefix, StringComparison.Ordinal))
                return reference.Substring(prefix.Length);
        return reference;
    }
}
