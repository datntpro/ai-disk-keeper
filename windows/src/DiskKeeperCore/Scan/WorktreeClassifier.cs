using DiskKeeperCore.Git;
using DiskKeeperCore.Model;

namespace DiskKeeperCore.Scan;

/// <summary>Outcome of classifying one linked worktree: a tier plus a human explanation of the verdict.</summary>
public readonly record struct WorktreeVerdict(RiskTier Tier, string Explanation);

/// <summary>
/// Pure decision for a LINKED worktree: it is <see cref="RiskTier.Safe"/> only when git proves it is merged
/// into the remote default branch, has a clean working tree, holds no stash, and has no commit that is on no
/// remote. Anything dirty, unpushed, stashed, not-merged OR unknown is <see cref="RiskTier.Review"/> with a
/// reason — never Safe (fail closed, invariant 2/4). The main checkout is never fed here; the scanner lists
/// it as context only, so <c>notMain</c> is structural and not re-checked.
/// </summary>
public static class WorktreeClassifier
{
    public static WorktreeVerdict Classify(GitState git)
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

        if (reasons.Count == 0)
            return new WorktreeVerdict(RiskTier.Safe,
                $"Merged into {ShortRef(git.DefaultBranchRef!)}, clean, no stashes, all commits pushed.");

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
