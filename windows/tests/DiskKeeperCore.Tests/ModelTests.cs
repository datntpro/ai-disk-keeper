using System.Text.Json;
using DiskKeeperCore;
using DiskKeeperCore.Model;
using Xunit;

namespace DiskKeeperCore.Tests;

public class ModelTests
{
    private static ScanItem MakeItem(string path, long size, RiskTier tier, ItemCategory category,
        string ruleId = "t.r", CleanupMethod? cleanup = null, ProjectRef? project = null)
        => ScanItem.Create(
            path: path,
            displayName: "x",
            tool: ToolId.ClaudeCode,
            category: category,
            sizeAllocated: size,
            sizeLogical: size,
            fileCount: 1,
            lastModified: DateTimeOffset.UnixEpoch,
            tier: tier,
            explanation: "why",
            ruleId: ruleId,
            cleanup: cleanup,
            project: project);

    [Fact]
    public void RiskTier_Ordering_And_Selectability()
    {
        Assert.True(RiskTier.Safe.Rank() < RiskTier.Review.Rank());
        Assert.True(RiskTier.Review.Rank() < RiskTier.Keep.Rank());
        Assert.Equal(RiskTier.Keep, RiskTier.Safe.EscalatedTo(RiskTier.Keep));
        Assert.Equal(RiskTier.Review, RiskTier.Review.EscalatedTo(RiskTier.Safe));
        Assert.True(RiskTier.Safe.IsSelectable());
        Assert.False(RiskTier.Keep.IsSelectable());
        Assert.True(RiskTier.Safe.IsBulkSelectable());
        Assert.False(RiskTier.Review.IsBulkSelectable());
    }

    [Fact]
    public void ItemCategory_RuleCategories_And_NeverBulk()
    {
        Assert.True(ItemCategory.AiToolData.IsRuleCategory());
        Assert.False(ItemCategory.LargeFile.IsRuleCategory());
        Assert.True(ItemCategory.ModelWeights.IsNeverBulkSelectable());
        Assert.False(ItemCategory.AiToolData.IsNeverBulkSelectable());
    }

    [Fact]
    public void ToolId_Validation()
    {
        Assert.True(ToolId.IsValid("claude-code"));
        Assert.False(ToolId.IsValid("Claude"));
        Assert.False(ToolId.IsValid("-x"));
        Assert.False(ToolId.IsValid("x-"));
        Assert.False(ToolId.IsValid(""));
        Assert.Equal("Claude Code", ToolId.ClaudeCode.KnownDisplayName);
    }

    [Fact]
    public void ScanItem_Create_Normalizes_And_ComputesId()
    {
        var item = MakeItem(@"C:\Users\dat\.claude\todos\", 10, RiskTier.Safe, ItemCategory.AiToolData, "claude-code.todos");
        Assert.Equal(@"C:\Users\dat\.claude\todos", item.Path);
        Assert.Equal(@"claude-code.todos|C:\Users\dat\.claude\todos", item.Id);
        Assert.True(item.IsSelectable);
        Assert.True(item.IsBulkSelectable);
    }

    [Fact]
    public void ScanItem_Keep_Or_None_NotSelectable()
    {
        var keep = MakeItem(@"C:\Users\dat\a", 1, RiskTier.Keep, ItemCategory.AiToolData);
        Assert.False(keep.IsSelectable);
        var reportOnly = MakeItem(@"C:\Users\dat\b", 1, RiskTier.Safe, ItemCategory.Docker, cleanup: CleanupMethod.None);
        Assert.False(reportOnly.IsSelectable);
    }

    [Fact]
    public void ScanItem_ModelWeights_NotBulkSelectable()
    {
        var item = MakeItem(@"C:\Users\dat\m", 1, RiskTier.Safe, ItemCategory.ModelWeights);
        Assert.True(item.IsSelectable);
        Assert.False(item.IsBulkSelectable);
    }

    [Fact]
    public void ScanItem_ReclaimableBytes_ClampedToAllocated()
    {
        var item = ScanItem.Create(@"C:\Users\dat\x", "x", ToolId.Files, ItemCategory.LargeFile,
            sizeAllocated: 100, sizeLogical: 100, fileCount: 1, lastModified: null,
            tier: RiskTier.Review, explanation: "e", ruleId: "files.large", reclaimableBytes: 500);
        Assert.Equal(100, item.ReclaimableBytes);
    }

    [Fact]
    public void ScanItem_JsonRoundTrip()
    {
        var item = MakeItem(@"C:\Users\dat\.claude\todos", 42, RiskTier.Safe, ItemCategory.AiToolData, "claude-code.todos");
        var json = JsonSerializer.Serialize(item, DiskKeeperJson.Options);
        Assert.Contains("\"tier\":\"safe\"", json);
        Assert.Contains("\"category\":\"aiToolData\"", json);
        var back = JsonSerializer.Deserialize<ScanItem>(json, DiskKeeperJson.Options)!;
        Assert.Equal(item.Id, back.Id);
        Assert.Equal(item.Path, back.Path);
        Assert.Equal(item.Tier, back.Tier);
        Assert.Equal(item.SizeAllocated, back.SizeAllocated);
    }

    [Fact]
    public void CleanupMethod_JsonRoundTrip()
    {
        var tc = CleanupMethod.ToolCommand("docker", new[] { "builder", "prune" });
        var json = JsonSerializer.Serialize(tc, DiskKeeperJson.Options);
        var back = JsonSerializer.Deserialize<CleanupMethod>(json, DiskKeeperJson.Options)!;
        Assert.Equal(tc, back);

        var worktree = CleanupMethod.TrashWorktree(@"C:\repo");
        var back2 = JsonSerializer.Deserialize<CleanupMethod>(
            JsonSerializer.Serialize(worktree, DiskKeeperJson.Options), DiskKeeperJson.Options)!;
        Assert.Equal(worktree, back2);
    }

    [Fact]
    public void ScanItem_Decode_RejectsRelativePath()
    {
        var bad = "{\"id\":\"x\",\"path\":\"relative\\\\path\",\"displayName\":\"d\",\"tool\":\"git\",\"category\":\"worktree\",\"sizeAllocated\":0,\"sizeLogical\":0,\"fileCount\":0,\"tier\":\"safe\",\"explanation\":\"e\",\"ruleID\":\"r\",\"cleanup\":{\"kind\":\"trash\"}}";
        Assert.ThrowsAny<JsonException>(() => JsonSerializer.Deserialize<ScanItem>(bad, DiskKeeperJson.Options));
    }

    [Fact]
    public void ScanResult_Dedup_And_AggregatesSumToTotal()
    {
        var p = new ProjectRef(@"C:\Users\dat\repo", "repo");
        var items = new[]
        {
            MakeItem(@"C:\Users\dat\a", 100, RiskTier.Safe, ItemCategory.AiToolData, "a.r", project: p),
            MakeItem(@"C:\Users\dat\b", 200, RiskTier.Review, ItemCategory.SystemJunk, "b.r"),
            MakeItem(@"C:\Users\dat\a", 999, RiskTier.Keep, ItemCategory.Docker, "a.r"), // dup id of first
        };
        var result = ScanResult.Create(items, DateTimeOffset.UnixEpoch);
        Assert.Equal(2, result.Items.Count);

        var total = result.Total;
        Assert.Equal(2, total.ItemCount);
        Assert.Equal(300, total.AllocatedBytes);

        var byTier = result.TotalsByTier;
        Assert.Equal(3, byTier.Count); // always all three tiers
        Assert.Equal(total.AllocatedBytes, byTier.Values.Sum(t => t.AllocatedBytes));

        var byCategory = result.TotalsByCategory;
        Assert.Equal(total.AllocatedBytes, byCategory.Values.Sum(t => t.AllocatedBytes));

        Assert.Equal(100, result.TotalsByProject[p].AllocatedBytes);
        Assert.Equal(200, result.UnattributedTotals.AllocatedBytes);
    }

    [Fact]
    public void ScanResult_TopItems_OrderedBySizeThenId()
    {
        var items = new[]
        {
            MakeItem(@"C:\Users\dat\a", 10, RiskTier.Safe, ItemCategory.AiToolData, "a.r"),
            MakeItem(@"C:\Users\dat\b", 30, RiskTier.Safe, ItemCategory.AiToolData, "b.r"),
            MakeItem(@"C:\Users\dat\c", 20, RiskTier.Safe, ItemCategory.AiToolData, "c.r"),
        };
        var result = ScanResult.Create(items, DateTimeOffset.UnixEpoch);
        var top = result.TopItems(2);
        Assert.Equal(2, top.Count);
        Assert.Equal(30, top[0].SizeAllocated);
        Assert.Equal(20, top[1].SizeAllocated);
        Assert.Empty(result.TopItems(0));
    }

    [Fact]
    public void ProjectRef_EqualityByIdOnly()
    {
        var a = new ProjectRef(@"C:\repo", "Repo One");
        var b = new ProjectRef(@"C:\repo", "Different Name");
        Assert.Equal(a, b);
        Assert.Equal(a.GetHashCode(), b.GetHashCode());
    }
}
