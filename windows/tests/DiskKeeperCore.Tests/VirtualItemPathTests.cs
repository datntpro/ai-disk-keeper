using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>Virtual item paths: absolute, parseable, and recognised by <see cref="ScanItem.IsVirtual"/>.</summary>
public class VirtualItemPathTests
{
    [Fact]
    public void Make_is_absolute_and_round_trips()
    {
        string path = VirtualItemPath.Make("docker", "image", "abc123");

        Assert.True(WindowsPath.IsAbsolute(path));
        Assert.True(VirtualItemPath.TryParse(path, out var ns));
        Assert.Equal("docker", ns);
    }

    [Fact]
    public void Namespace_is_folded_case_insensitively()
    {
        Assert.True(VirtualItemPath.TryParse(@"\\AIDiskKeeper-Virtual\Docker\image\x", out var ns));
        Assert.Equal("docker", ns);
    }

    [Theory]
    [InlineData(@"C:\Users\test\file.txt")]
    [InlineData(@"\\server\share\file")]
    public void Real_paths_are_not_virtual(string path)
    {
        Assert.False(VirtualItemPath.TryParse(path, out _));
    }

    [Fact]
    public void ScanItem_on_a_virtual_path_is_virtual()
    {
        var item = ScanItem.Create(
            path: VirtualItemPath.Make("docker", "volume", "v1"),
            displayName: "v1", tool: ToolId.Docker, category: ItemCategory.Docker,
            sizeAllocated: 10, sizeLogical: 10, fileCount: 1, lastModified: null,
            tier: RiskTier.Review, explanation: "x", ruleId: "docker.volume", cleanup: CleanupMethod.None);

        Assert.True(item.IsVirtual);
    }

    [Fact]
    public void ScanItem_on_a_real_path_is_not_virtual()
    {
        var item = ScanItem.Create(
            path: @"C:\Users\test\build", displayName: "build", tool: ToolId.Git,
            category: ItemCategory.BuildArtifact, sizeAllocated: 10, sizeLogical: 10, fileCount: 1,
            lastModified: null, tier: RiskTier.Safe, explanation: "x", ruleId: "r");

        Assert.False(item.IsVirtual);
    }
}
