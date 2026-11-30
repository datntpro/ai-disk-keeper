using DiskKeeperCore.Git;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>Pure parsing of <c>git worktree list --porcelain</c>; no git process involved.</summary>
public class WorktreePorcelainTests
{
    [Fact]
    public void Parses_main_linked_detached_and_bare()
    {
        const string output =
            "worktree C:/repos/proj\n" +
            "HEAD 1111111111111111111111111111111111111111\n" +
            "branch refs/heads/main\n" +
            "\n" +
            "worktree C:/repos/wt/feature\n" +
            "HEAD 2222222222222222222222222222222222222222\n" +
            "branch refs/heads/feature\n" +
            "\n" +
            "worktree C:/repos/wt/detached\n" +
            "HEAD 3333333333333333333333333333333333333333\n" +
            "detached\n" +
            "\n" +
            "worktree C:/repos/wt/locked\n" +
            "HEAD 4444444444444444444444444444444444444444\n" +
            "branch refs/heads/locked\n" +
            "locked under maintenance\n";

        var entries = GitInspector.ParseWorktreePorcelain(output);

        Assert.Equal(4, entries.Count);

        Assert.True(entries[0].IsMain);
        Assert.Equal("C:/repos/proj", entries[0].Path);
        Assert.Equal("refs/heads/main", entries[0].Branch);

        Assert.False(entries[1].IsMain);
        Assert.Equal("refs/heads/feature", entries[1].Branch);

        Assert.True(entries[2].IsDetached);
        Assert.Null(entries[2].Branch);

        Assert.True(entries[3].IsLocked);
        Assert.Equal("under maintenance", entries[3].LockReason);
    }

    [Fact]
    public void Handles_crlf_and_trailing_blank_lines()
    {
        const string output = "worktree C:/a\r\nbare\r\n\r\n";
        var entries = GitInspector.ParseWorktreePorcelain(output);
        Assert.Single(entries);
        Assert.True(entries[0].IsBare);
        Assert.True(entries[0].IsMain);
    }

    [Fact]
    public void Empty_output_yields_no_entries()
        => Assert.Empty(GitInspector.ParseWorktreePorcelain(""));
}
