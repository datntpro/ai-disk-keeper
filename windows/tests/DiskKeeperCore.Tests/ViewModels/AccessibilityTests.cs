using System.Runtime.CompilerServices;
using DiskKeeperApp.ViewModels;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Scan;
using DiskKeeperCore.Model;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class AccessibilityTests
{
    private static readonly string[] Keys =
    {
        "a11y.row", "a11y.select", "a11y.locked.keep", "a11y.locked.reportOnly",
        "a11y.scanStarted", "a11y.scanFinished", "shortcut.scan", "shortcut.stop",
    };

    private static ScanItem Item(string path, RiskTier tier, long size = 2048)
        => ScanItem.Create(path, System.IO.Path.GetFileName(path), ToolId.Cursor, ItemCategory.BuildArtifact,
            size, size, 1, DateTimeOffset.UnixEpoch, tier, "why", "rule." + path.GetHashCode());

    [Fact]
    public void Every_accessibility_key_exists_in_both_languages()
    {
        foreach (var lang in new[] { AppLanguage.English, AppLanguage.Vietnamese })
        {
            var s = Strings.For(lang);
            foreach (var key in Keys)
                Assert.NotEqual(key, s[key]); // a missing key echoes itself
        }
        Assert.NotEqual(Strings.For(AppLanguage.English)["a11y.locked.keep"], Strings.For(AppLanguage.Vietnamese)["a11y.locked.keep"]);
    }

    [Fact]
    public void Row_accessible_name_has_name_tier_and_size_in_both_languages()
    {
        var item = Item(@"C:\Users\d\cache", RiskTier.Review);
        var en = new ScanItemRow(item, Strings.For(AppLanguage.English));
        var vi = new ScanItemRow(item, Strings.For(AppLanguage.Vietnamese));

        Assert.Equal("cache, Review, 2.0 KB", en.AccessibleName);
        Assert.Equal("Select cache, Review, 2.0 KB", en.SelectAccessibleName);
        Assert.Equal("cache, Cần xem, 2.0 KB", vi.AccessibleName);
        Assert.StartsWith("Chọn cache", vi.SelectAccessibleName);
    }

    [Fact]
    public void Keep_row_explains_why_it_is_locked_and_selectable_rows_do_not()
    {
        var s = Strings.For(AppLanguage.English);
        var keep = new ScanItemRow(Item(@"C:\Users\d\keep", RiskTier.Keep), s);
        var safe = new ScanItemRow(Item(@"C:\Users\d\safe", RiskTier.Safe), s);

        Assert.Equal(s["a11y.locked.keep"], keep.LockedTooltip);
        Assert.Contains(s["a11y.locked.keep"], keep.AccessibleName);
        Assert.Equal(keep.AccessibleName, keep.ToString());
        Assert.Equal(s["a11y.locked.keep"], keep.LockedReason);
        Assert.Null(safe.LockedTooltip);
        Assert.Equal(string.Empty, safe.LockedReason);
    }

    private sealed class Source : IScanSource
    {
        private readonly IReadOnlyList<ScanEvent> _events;
        public Source(IEnumerable<ScanEvent> events) => _events = events.ToList();
        public async IAsyncEnumerable<ScanEvent> ScanAsync([EnumeratorCancellation] CancellationToken ct = default)
        {
            foreach (var ev in _events) { yield return ev; await Task.Yield(); }
        }
    }

    [Fact]
    public async Task Scan_announces_start_and_finish()
    {
        var items = new[] { Item(@"C:\Users\d\a", RiskTier.Safe, 1024), Item(@"C:\Users\d\b", RiskTier.Safe, 1024) };
        var events = new List<ScanEvent>
        {
            new ScanStarted(Guid.NewGuid(), DateTimeOffset.UnixEpoch, new[] { "rules" }),
            new ScanFinished(ScanResult.Create(items, DateTimeOffset.UnixEpoch, finishedAt: DateTimeOffset.UnixEpoch)),
        };
        var vm = new ScanViewModel(() => new Source(events), dispatch: a => a());
        var messages = new List<string>();
        vm.Announced += messages.Add;

        await vm.RunScanAsync();

        Assert.Equal(2, messages.Count);
        Assert.Equal("Scan started.", messages[0]);
        Assert.Equal("Scan finished. " + vm.TotalsSummary, messages[1]);
        Assert.Equal("Scan (Ctrl+R)", vm.ScanTooltip);
        Assert.Contains("2 items", messages[1]);
    }
}
