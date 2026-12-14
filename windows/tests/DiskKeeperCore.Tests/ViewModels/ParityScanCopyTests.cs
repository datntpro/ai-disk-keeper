using DiskKeeperApp.ViewModels;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Presentation;
using DiskKeeperApp.ViewModels.Scan;
using DiskKeeperCore.Model;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class ParityScanCopyTests
{
    private static ScanItem Item(string path, long size, CleanupMethod cleanup, string ruleId, string explanation = "en text",
        IReadOnlyDictionary<string, string>? localized = null, long? counted = null, ToolId? tool = null,
        ItemCategory category = ItemCategory.AiToolData)
        => ScanItem.Create(path, System.IO.Path.GetFileName(path), tool ?? ToolId.Codex, category, size, size, 1,
            DateTimeOffset.UnixEpoch, RiskTier.Review, explanation, ruleId, cleanup: cleanup,
            localizedExplanation: localized, countedBytes: counted);

    [Fact]
    public void Vietnamese_row_shows_the_vi_rule_text_and_falls_back_to_english()
    {
        var withVi = Item(@"C:\Users\d\a", 1, CleanupMethod.Trash, "r.a", localized: new Dictionary<string, string> { ["vi"] = "Văn bản vi" });
        var withoutVi = Item(@"C:\Users\d\b", 1, CleanupMethod.Trash, "r.b");

        Assert.Equal("Văn bản vi", new ScanItemRow(withVi, Strings.For(AppLanguage.Vietnamese)).Explanation);
        Assert.Equal("en text", new ScanItemRow(withVi, Strings.For(AppLanguage.English)).Explanation);
        Assert.Equal("en text", new ScanItemRow(withoutVi, Strings.For(AppLanguage.Vietnamese)).Explanation);
    }

    [Fact]
    public void Codex_day_folder_is_named_by_date_in_both_languages()
    {
        var item = Item(@"C:\Users\d\.codex\sessions\2026\12\14", 1, CleanupMethod.Trash, CodexSessionName.RuleId);
        Assert.Equal("Codex sessions · 14 Dec 2026", new ScanItemRow(item, Strings.For(AppLanguage.English)).Name);
        Assert.Equal("Phiên Codex · 14/12/2026", new ScanItemRow(item, Strings.For(AppLanguage.Vietnamese)).Name);
    }

    [Fact]
    public void Self_rule_title_is_shown_in_vietnamese_in_scan_preview_and_result_rows()
    {
        var item = ScanItem.Create(@"C:\Users\d\AppData\Roaming\Claude\Cache", "Web caches", ToolId.ClaudeDesktop,
            ItemCategory.AiToolData, 1, 1, 1, DateTimeOffset.UnixEpoch, RiskTier.Safe, "en text", "claude-desktop.web-cache",
            localizedTitle: new Dictionary<string, string> { ["vi"] = "Cache web" });
        var vi = Strings.For(AppLanguage.Vietnamese);
        var en = Strings.For(AppLanguage.English);
        Assert.Equal("Cache web", new ScanItemRow(item, vi).Name);
        Assert.Equal("Web caches", new ScanItemRow(item, en).Name);
        var plan = new DiskKeeperCore.Cleanup.CleanupPlanEntry(item, DiskKeeperCore.Cleanup.CleanupAction.Trash,
            Array.Empty<DiskKeeperCore.Cleanup.CleanupBlocker>(), null);
        Assert.Equal("Cache web", new DiskKeeperApp.ViewModels.Cleanup.CleanupPlanRow(plan, vi).Name);
        var res = new DiskKeeperCore.Cleanup.CleanupItemResult(item.Id, item.Path, 1, DiskKeeperCore.Cleanup.CleanupAction.Trash,
            new DiskKeeperCore.Cleanup.CleanupOutcome.Skipped(Array.Empty<DiskKeeperCore.Cleanup.CleanupBlocker>()), DateTimeOffset.UnixEpoch);
        Assert.Equal("Cache web", new DiskKeeperApp.ViewModels.Cleanup.CleanupResultRow(res, item, vi).Name);
        Assert.Equal("Web caches", new DiskKeeperApp.ViewModels.Cleanup.CleanupResultRow(res, item, en).Name);
    }

    [Fact]
    public void Codex_day_folder_result_row_uses_the_date_name_not_just_the_day_number()
    {
        var item = Item(@"C:\Users\d\.codex\sessions\2026\12\09", 1, CleanupMethod.Trash, CodexSessionName.RuleId);
        var res = new DiskKeeperCore.Cleanup.CleanupItemResult(item.Id, item.Path, 1, DiskKeeperCore.Cleanup.CleanupAction.Trash,
            new DiskKeeperCore.Cleanup.CleanupOutcome.Skipped(Array.Empty<DiskKeeperCore.Cleanup.CleanupBlocker>()), DateTimeOffset.UnixEpoch);
        Assert.Equal("Phiên Codex · 09/12/2026",
            new DiskKeeperApp.ViewModels.Cleanup.CleanupResultRow(res, item, Strings.For(AppLanguage.Vietnamese)).Name);
    }

    [Fact]
    public void Scan_tab_is_not_named_like_the_Scan_button()
    {
        foreach (var lang in new[] { AppLanguage.English, AppLanguage.Vietnamese })
        {
            var s = Strings.For(lang);
            Assert.NotEqual(s["scan.start"], s["tab.scan"]);
        }
    }

    [Theory]
    [InlineData(@"C:\Users\d\.codex\sessions\2026\13\14")]
    [InlineData(@"C:\Users\d\.codex\sessions\2026\02\30")]
    [InlineData(@"C:\Users\d\.codex\sessions\x\y\z")]
    public void Codex_name_falls_back_to_the_folder_name_when_not_a_date(string path)
    {
        var item = Item(path, 1, CleanupMethod.Trash, CodexSessionName.RuleId);
        Assert.Null(CodexSessionName.TryParseDay(path));
        Assert.Equal(System.IO.Path.GetFileName(path), new ScanItemRow(item, Strings.For(AppLanguage.English)).Name);
    }

    [Fact]
    public async Task Totals_use_counted_bytes_and_leave_report_only_out_of_reclaimable()
    {
        var items = new[]
        {
            Item(@"C:\Users\d\cache", 1000, CleanupMethod.Trash, "r.cache"),
            // Two models sharing a 900-byte blob: counted once.
            Item(@"C:\m\alpha", 1000, CleanupMethod.None, "model.ollama", counted: 1000, tool: ToolId.Ollama, category: ItemCategory.ModelWeights),
            // A Keep-tier item with a cleanup path is not reclaimable either.
            ScanItem.Create(@"C:\Users\d\recent", "recent", ToolId.Codex, ItemCategory.AiToolData, 5000, 5000, 1,
                DateTimeOffset.UnixEpoch, RiskTier.Keep, "x", "r.recent", cleanup: CleanupMethod.Trash),
            Item(@"C:\m\beta", 950, CleanupMethod.None, "model.ollama", counted: 50, tool: ToolId.Ollama, category: ItemCategory.ModelWeights),
        };
        var events = new List<ScanEvent> { new ScanStarted(Guid.NewGuid(), DateTimeOffset.UnixEpoch, new[] { "rules" }) };
        events.AddRange(items.Select(i => (ScanEvent)new ScanItemFound(i)));
        events.Add(new ScanFinished(ScanResult.Create(items, DateTimeOffset.UnixEpoch, finishedAt: DateTimeOffset.UnixEpoch)));
        var vm = new ScanViewModel(() => new Scripted(events), dispatch: a => a(), language: AppLanguage.English);

        await vm.RunScanAsync();

        Assert.Contains($"{Bytes.Human(1000)} reclaimable", vm.TotalsSummary);   // the cache only
        var ollama = vm.Groups.Single(g => g.Key.Contains("ollama", StringComparison.OrdinalIgnoreCase));
        Assert.Equal(1050, ollama.Bytes);                                  // disk usage counts the shared blob once
    }

    private sealed class Scripted : IScanSource
    {
        private readonly IReadOnlyList<ScanEvent> _events;
        public Scripted(IEnumerable<ScanEvent> events) => _events = events.ToList();
        public async IAsyncEnumerable<ScanEvent> ScanAsync([System.Runtime.CompilerServices.EnumeratorCancellation] CancellationToken ct = default)
        {
            foreach (var ev in _events) { yield return ev; await Task.Yield(); }
        }
    }
}

public class StoreWordingTests
{
    [Fact]
    public void Category_and_safe_tier_copy_avoid_junk_and_trash()
    {
        var en = Strings.For(AppLanguage.English);
        var vi = Strings.For(AppLanguage.Vietnamese);
        Assert.Equal("Temporary files", en["category.systemJunk"]);
        Assert.Equal("Tệp tạm", vi["category.systemJunk"]);
        Assert.Contains("Recycle Bin", en["tier.safe.long"]);
        Assert.DoesNotContain("Trash", en["tier.safe.long"]);
        foreach (var s in new[] { en, vi })
            Assert.DoesNotContain("junk", s["category.systemJunk"], StringComparison.OrdinalIgnoreCase);
    }
}
