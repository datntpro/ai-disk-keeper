using DiskKeeperCore.Model;
using DiskKeeperCore.Rules;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>RuleScanner fills <see cref="ScanItem.LocalizedTitle"/> only when the item is named after its rule (self match).</summary>
public class RuleScannerLocalizedTitleTests
{
    private static LoadedRule Rule(string id, string title, string path, RuleMatch match) => new()
    {
        Tool = ToolId.Codex,
        Id = id,
        Title = title,
        Category = ItemCategory.AiToolData,
        Paths = new[] { path },
        Match = match,
        Tier = RiskTier.Safe,
        Explanation = "en",
        Localized = new Dictionary<string, LocalizedText> { ["vi"] = new() { Title = title + " vi", Explanation = "vi" } },
    };

    [Fact]
    public async Task Self_rule_items_get_the_vi_title_and_children_and_find_rules_keep_folder_names()
    {
        var home = Path.Combine(Path.GetTempPath(), "adk-rs-" + Guid.NewGuid().ToString("N"));
        var temp = Path.Combine(home, "AppData", "Local", "Temp");
        try
        {
            ScanTestKit.WriteFile(Path.Combine(home, "selfdir", "f.bin"), 16);
            ScanTestKit.WriteFile(Path.Combine(home, "kids", "child1", "f.bin"), 16);
            ScanTestKit.WriteFile(Path.Combine(home, "tree", "deep", "f.bin"), 16);
            ScanTestKit.WriteFile(Path.Combine(home, "tree", "marker.txt"), 16);

            var rules = new[]
            {
                Rule("t.self", "Self thing", Path.Combine(home, "selfdir"), new RuleMatch { Kind = MatchKind.Self }),
                Rule("t.children", "Kids", Path.Combine(home, "kids"), new RuleMatch { Kind = MatchKind.Children, Type = "directory" }),
                Rule("t.find", "Found", Path.Combine(home, "tree"),
                    new RuleMatch { Kind = MatchKind.Find, Name = "deep", Marker = "marker.txt", Type = "directory", MaxDepth = 3 }),
            };
            var sink = new CollectingSink();
            await new RuleScanner(rules).ScanAsync(ScanTestKit.Context(home, temp), sink, CancellationToken.None);

            var self = Assert.Single(sink.Items, i => i.RuleId == "t.self");
            Assert.Equal("Self thing", self.DisplayName);
            Assert.Equal("Self thing vi", self.LocalizedTitle["vi"]);

            var child = Assert.Single(sink.Items, i => i.RuleId == "t.children");
            Assert.Equal("child1", child.DisplayName);
            Assert.Empty(child.LocalizedTitle);

            var found = Assert.Single(sink.Items, i => i.RuleId == "t.find");
            Assert.Equal("deep", found.DisplayName);
            Assert.Empty(found.LocalizedTitle);
        }
        finally { try { Directory.Delete(home, true); } catch { } }
    }
}
