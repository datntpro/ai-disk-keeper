using DiskKeeperCore.Git;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>
/// The classifier is pure: a worktree is Safe only when EVERY gate passes — merged + clean + no stash + no
/// unpushed + no precious ignored file + no process holding it + this app not running in it + idle. Anything
/// that fails or is unknown is Review with a reason.
/// </summary>
public class WorktreeClassifierTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-11-30T12:00:00Z");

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
        NoPreciousIgnored = true,
    };

    /// <summary>A runtime where the live gates all pass: nothing holds it, not our cwd, idle for days.</summary>
    private static WorktreeRuntime IdleFree() => new()
    {
        Holders = Array.Empty<ProcessHold>(),
        ContainsOwnWorkingDir = false,
        LastActivity = Now - TimeSpan.FromHours(100),
        Now = Now,
        IdleThreshold = TimeSpan.FromHours(24),
    };

    [Fact]
    public void All_good_is_safe()
    {
        var v = WorktreeClassifier.Classify(MergedClean(), IdleFree());
        Assert.Equal(RiskTier.Safe, v.Tier);
        Assert.Contains("origin/main", v.Explanation);
    }

    [Fact]
    public void Dirty_is_review_with_reason()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { IsClean = false, DirtyCount = 3 }, IdleFree());
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("3 uncommitted changes", v.Explanation);
    }

    [Fact]
    public void Stash_blocks_safe()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { StashCount = 1 }, IdleFree());
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("stash", v.Explanation);
    }

    [Fact]
    public void Unpushed_blocks_safe()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { CommitsNotOnAnyRemote = 2 }, IdleFree());
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("2 commits on no remote", v.Explanation);
    }

    [Fact]
    public void Not_merged_blocks_safe()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { IsMergedIntoDefault = false }, IdleFree());
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("not merged into origin/main", v.Explanation);
    }

    [Fact]
    public void No_remote_default_is_never_safe()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { DefaultBranchRef = null, IsMergedIntoDefault = null }, IdleFree());
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("no remote default branch", v.Explanation);
    }

    [Fact]
    public void Unknown_git_facts_fail_closed()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { IsClean = null }, IdleFree());
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("working-tree state unknown", v.Explanation);
    }

    [Fact]
    public void Git_error_is_review()
    {
        var v = WorktreeClassifier.Classify(new GitState { Path = @"C:\x", Error = "fatal: not a git repository" }, IdleFree());
        Assert.Equal(RiskTier.Review, v.Tier);
    }

    // MARK: new Safe-gate checks (v5a)

    [Fact]
    public void Precious_ignored_file_blocks_safe()
    {
        var v = WorktreeClassifier.Classify(
            MergedClean() with { NoPreciousIgnored = false, PreciousIgnoredExample = ".env" }, IdleFree());
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("secret", v.Explanation);
        Assert.Contains(".env", v.Explanation);
    }

    [Fact]
    public void Precious_ignored_unknown_fails_closed()
    {
        var v = WorktreeClassifier.Classify(MergedClean() with { NoPreciousIgnored = null }, IdleFree());
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("ignored-file state unknown", v.Explanation);
    }

    [Fact]
    public void A_process_holding_the_tree_blocks_safe()
    {
        var runtime = IdleFree() with { Holders = new[] { new ProcessHold(1234, "node.exe") } };
        var v = WorktreeClassifier.Classify(MergedClean(), runtime);
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("using files here", v.Explanation);
    }

    [Fact]
    public void Unreadable_process_state_fails_closed()
    {
        var runtime = IdleFree() with { Holders = null };
        var v = WorktreeClassifier.Classify(MergedClean(), runtime);
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("running-process state unknown", v.Explanation);
    }

    [Fact]
    public void This_app_running_in_the_tree_blocks_safe()
    {
        var runtime = IdleFree() with { ContainsOwnWorkingDir = true };
        var v = WorktreeClassifier.Classify(MergedClean(), runtime);
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("this app is running here", v.Explanation);
    }

    [Fact]
    public void Recent_activity_blocks_safe()
    {
        var runtime = IdleFree() with { LastActivity = Now - TimeSpan.FromMinutes(5) };
        var v = WorktreeClassifier.Classify(MergedClean(), runtime);
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("recent activity", v.Explanation);
    }

    [Fact]
    public void Unknown_activity_time_fails_closed()
    {
        var runtime = IdleFree() with { LastActivity = null };
        var v = WorktreeClassifier.Classify(MergedClean(), runtime);
        Assert.Equal(RiskTier.Review, v.Tier);
        Assert.Contains("last-activity time unknown", v.Explanation);
    }
}
