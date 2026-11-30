using DiskKeeperCore.Git;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>A readable in-use probe that never reports a holder: keeps the worktree process gate deterministic.</summary>
internal sealed class EmptyProbe : IInUseProbe
{
    public static readonly EmptyProbe Instance = new();
    public InUseSnapshot Probe(IReadOnlyList<string> paths, CancellationToken ct)
        => InUseSnapshot.FromHolders(new Dictionary<string, ProcessHold>(StringComparer.Ordinal));
}

/// <summary>
/// End-to-end worktree scan against a REAL git repository built in a temp tree. Proves discovery, the
/// merged/clean/pushed Safe gate, the Review reasons for dirty / unpushed worktrees, that the main checkout
/// is never emitted, and that the scan leaves the working trees byte-for-byte unchanged. Runs on the
/// <c>windows-latest</c> CI job, where Git for Windows is installed.
/// </summary>
public class WorktreeScannerTests : IDisposable
{
    private readonly string _base;
    private readonly string _home;
    private readonly string _temp;
    private readonly string _proj;

    private static readonly IReadOnlyDictionary<string, string> GitEnv = new Dictionary<string, string>
    {
        ["GIT_AUTHOR_NAME"] = "adk-test",
        ["GIT_AUTHOR_EMAIL"] = "adk@test.local",
        ["GIT_COMMITTER_NAME"] = "adk-test",
        ["GIT_COMMITTER_EMAIL"] = "adk@test.local",
        ["GIT_TERMINAL_PROMPT"] = "0",
    };

    public WorktreeScannerTests()
    {
        _base = Path.Combine(Path.GetTempPath(), "adk-wt-" + Guid.NewGuid().ToString("N"));
        _home = Path.Combine(_base, "home");
        _temp = Path.Combine(_home, "AppData", "Local", "Temp");
        _proj = Path.Combine(_home, "proj");
        Directory.CreateDirectory(_temp);
    }

    public void Dispose()
    {
        try { Directory.Delete(_base, recursive: true); } catch { /* best effort */ }
    }

    private static string Git(string cwd, params string[] args)
    {
        var result = DefaultProcessRunner.Instance.Run(
            GitExecutable.Resolve(), args, cwd, GitEnv, TimeSpan.FromSeconds(60), CancellationToken.None);
        Assert.True(result.Succeeded, $"git {string.Join(' ', args)} failed: {result.Stderr}{result.Stdout}");
        return result.Stdout.Trim();
    }

    private void BuildScenario()
    {
        string wt = Path.Combine(_home, "wt");
        Directory.CreateDirectory(_proj);
        Directory.CreateDirectory(wt);

        Git(_home, "init", "-b", "main", "proj");
        File.WriteAllText(Path.Combine(_proj, "a.txt"), "a");
        Git(_proj, "add", "a.txt");
        Git(_proj, "commit", "-m", "c0");

        // merged-feature: a commit that is merged into main.
        Git(_proj, "checkout", "-b", "merged-feature");
        File.WriteAllText(Path.Combine(_proj, "b.txt"), "b");
        Git(_proj, "add", "b.txt");
        Git(_proj, "commit", "-m", "c1");
        Git(_proj, "checkout", "main");
        Git(_proj, "merge", "--ff-only", "merged-feature");

        // Simulate a pushed remote default branch WITHOUT a network remote: point the remote-tracking ref
        // at the current main, so "merged + all commits on a remote" holds for merged-feature.
        string mainSha = Git(_proj, "rev-parse", "main");
        Git(_proj, "update-ref", "refs/remotes/origin/main", mainSha);
        Git(_proj, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main");

        Git(_proj, "branch", "dirty-feature", "main");
        Git(_proj, "branch", "unpushed-feature", "main");

        Git(_proj, "worktree", "add", Path.Combine(wt, "merged"), "merged-feature");
        Git(_proj, "worktree", "add", Path.Combine(wt, "dirty"), "dirty-feature");
        Git(_proj, "worktree", "add", Path.Combine(wt, "unpushed"), "unpushed-feature");

        // Dirty: an untracked file.
        File.WriteAllText(Path.Combine(wt, "dirty", "scratch.txt"), "wip");

        // Unpushed: a commit that is on no remote and not merged.
        File.WriteAllText(Path.Combine(wt, "unpushed", "c.txt"), "c");
        Git(Path.Combine(wt, "unpushed"), "add", "c.txt");
        Git(Path.Combine(wt, "unpushed"), "commit", "-m", "c2");
    }

    [WindowsOnlyFact]
    public async Task Classifies_worktrees_and_leaves_trees_unchanged()
    {
        BuildScenario();

        var context = ScanTestKit.Context(_home, _temp);
        var sink = new CollectingSink();

        var before = ScanTestKit.Snapshot(_home, skipGit: true);
        // idleThreshold Zero: the just-built worktrees count as idle, so the merged one can reach Safe and the
        // full Safe gate is exercised end to end. A fixed empty in-use probe keeps the process gate
        // deterministic (the live Restart Manager probe has its own behaviour and timing); precious ignored
        // files come from real git (none here).
        await new WorktreeScanner(new[] { _home }, idleThreshold: TimeSpan.Zero, inUseProbe: EmptyProbe.Instance)
            .ScanAsync(context, sink, CancellationToken.None);
        var after = ScanTestKit.Snapshot(_home, skipGit: true);

        // Three linked worktrees; the main checkout is context only.
        Assert.Equal(3, sink.Items.Count);
        Assert.All(sink.Items, i => Assert.Equal(ItemCategory.Worktree, i.Category));
        Assert.All(sink.Items, i => Assert.Equal(ToolId.Git, i.Tool));
        Assert.All(sink.Items, i => Assert.False(i.IsSelectable)); // v3 is report-only
        Assert.All(sink.Items, i => Assert.EndsWith("proj", i.Project!.Id, StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(sink.Items, i => i.Path.Equals(DiskKeeperCore.Safety.WindowsPath.Lexical(_proj), StringComparison.OrdinalIgnoreCase));

        var merged = Assert.Single(sink.Items, i => i.Path.EndsWith("merged", StringComparison.OrdinalIgnoreCase));
        Assert.Equal(RiskTier.Safe, merged.Tier);

        var dirty = Assert.Single(sink.Items, i => i.Path.EndsWith("dirty", StringComparison.OrdinalIgnoreCase));
        Assert.Equal(RiskTier.Review, dirty.Tier);
        Assert.Contains("uncommitted", dirty.Explanation);

        var unpushed = Assert.Single(sink.Items, i => i.Path.EndsWith("unpushed", StringComparison.OrdinalIgnoreCase));
        Assert.Equal(RiskTier.Review, unpushed.Tier);

        ScanTestKit.AssertUnchanged(before, after);
    }
}
