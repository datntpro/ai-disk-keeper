using DiskKeeperCore.Git;
using DiskKeeperCore.Model;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>The classifier is pure: Safe only when merged + clean + no stash + no unpushed, else Review with a reason.</summary>
public class WorktreeClassifierTests
{
    private static GitState MergedClean() => new()
    {
        Path = @"C:\repos\wt\feature",
        Head = GitState.HeadKind.Branch,
        BranchName = "feature",
        IsClean = true,
        DirtyCount = 0,
        StashCount = 0,
        CommitsNotOnAnyRemote = 0,
        DefaultBranchRef = "refs/remotes/origin/main",
        IsMergedIntoDefault = true,
    };

    [Fact]
    public void All_good_is_safe()
    {
        var v = WorktreeClassifier.Classify(MergedClean());
        Assert.Equal(RiskTier.Safe, v.Tier);
        Assert.Contains("origin/main", v.Explanation);
    }

    [Fact]
    public void Dirty_is_review_with_reason()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { IsClean = false, DirtyCount = 3 });
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("3 uncommitted changes", v.Explanation);
    }

    [Fact]
    public void Stash_blocks_safe()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { StashCount = 1 });
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("stash", v.Explanation);
    }

    [Fact]
    public void Unpushed_blocks_safe()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { CommitsNotOnAnyRemote = 2 });
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("2 commits on no remote", v.Explanation);
    }

    [Fact]
    public void Not_merged_blocks_safe()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { IsMergedIntoDefault = false });
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("not merged into origin/main", v.Explanation);
    }

    [Fact]
    public void No_remote_default_is_never_safe()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { DefaultBranchRef = null, IsMergedIntoDefault = null });
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("no remote default branch", v.Explanation);
    }

    [Fact]
    public void Unknown_facts_fail_closed()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { IsClean = null });
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("working-tree state unknown", v.Explanation);
    }

    [Fact]
    public void Git_error_is_review()
    {
        var v = WorktreeClassifier.Classify(new GitState { Path = @"C:\x", Error = "fatal: not a git repository" });
        Assert.Equal(RiskTier.Review, v.Tier);
    }
}
