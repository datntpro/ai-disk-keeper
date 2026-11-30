using DiskKeeperApp.ViewModels;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Presentation;
using DiskKeeperCore.Model;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class PresentationTests
{
    [Theory]
    [InlineData(0, "0 B")]
    [InlineData(512, "512 B")]
    [InlineData(1024, "1.0 KB")]
    [InlineData(1536, "1.5 KB")]
    [InlineData(1048576, "1.0 MB")]
    public void Bytes_human_is_1024_based(long bytes, string expected)
        => Assert.Equal(expected, Bytes.Human(bytes));

    [Fact]
    public void Tier_labels_differ_by_language()
    {
        var en = Strings.For(AppLanguage.English);
        var vi = Strings.For(AppLanguage.Vietnamese);

        Assert.Equal("Safe", TierPresentation.Label(RiskTier.Safe, en));
        Assert.Equal("Review", TierPresentation.Label(RiskTier.Review, en));
        Assert.Equal("Keep", TierPresentation.Label(RiskTier.Keep, en));

        Assert.Equal("An toàn", TierPresentation.Label(RiskTier.Safe, vi));
        Assert.Equal("Cần xem", TierPresentation.Label(RiskTier.Review, vi));
        Assert.Equal("Giữ lại", TierPresentation.Label(RiskTier.Keep, vi));
    }

    [Fact]
    public void Tier_colour_and_glyph_are_distinct_per_tier()
    {
        var colours = new[] { RiskTier.Safe, RiskTier.Review, RiskTier.Keep }.Select(TierPresentation.ColorHex).ToList();
        Assert.Equal(colours.Count, colours.Distinct().Count());

        var glyphs = new[] { RiskTier.Safe, RiskTier.Review, RiskTier.Keep }.Select(TierPresentation.Glyph).ToList();
        Assert.Equal(glyphs.Count, glyphs.Distinct().Count());
    }

    [Fact]
    public void Row_shows_name_tool_size_tier_and_flags()
    {
        var item = ScanItem.Create(@"C:\Users\d\cache", "cache", ToolId.Cursor, ItemCategory.AiToolData,
            2048, 2048, 3, DateTimeOffset.UnixEpoch, RiskTier.Review, "old chat history", "r.1",
            flags: new[] { ItemFlag.InUse, ItemFlag.SizeIncomplete }, inUseBy: "node");

        var row = new ScanItemRow(item, Strings.For(AppLanguage.English));

        Assert.Equal("cache", row.Name);
        Assert.Equal("Cursor", row.ToolDisplay);
        Assert.Equal("2.0 KB", row.SizeHuman);
        Assert.Equal("Review", row.TierLabel);
        Assert.Equal("old chat history", row.Explanation);
        Assert.True(row.HasFlags);
        Assert.Contains("node", row.FlagsText);          // in-use annotated with the process name
        Assert.Contains("lower bound", row.FlagsText);    // size-incomplete flag text
    }

    [Fact]
    public void Row_falls_back_to_tier_explanation_when_item_has_none()
    {
        var item = ScanItem.Create(@"C:\Users\d\x", "x", ToolId.Files, ItemCategory.LargeFile,
            10, 10, 1, DateTimeOffset.UnixEpoch, RiskTier.Keep, "", "r.1");

        var row = new ScanItemRow(item, Strings.For(AppLanguage.English));

        Assert.Equal(TierPresentation.ShortExplanation(RiskTier.Keep, Strings.For(AppLanguage.English)), row.Explanation);
    }

    [Fact]
    public void Unknown_strings_key_returns_the_key()
        => Assert.Equal("no.such.key", Strings.For(AppLanguage.English)["no.such.key"]);
}
