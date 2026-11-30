using System.Runtime.CompilerServices;
using DiskKeeperApp.ViewModels;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Scan;
using DiskKeeperCore.Model;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class ScanViewModelTests
{
    private static ScanItem Item(string path, long size, RiskTier tier, ToolId tool, ItemCategory category,
        IEnumerable<ItemFlag>? flags = null, string explanation = "why", string? inUseBy = null)
        => ScanItem.Create(path, System.IO.Path.GetFileName(path), tool, category, size, size, 1,
            DateTimeOffset.UnixEpoch, tier, explanation, "rule." + path.GetHashCode(), flags: flags, inUseBy: inUseBy);

    /// <summary>A scripted event source: yields a fixed list, honours cancellation between events.</summary>
    private sealed class ScriptedSource : IScanSource
    {
        private readonly IReadOnlyList<ScanEvent> _events;
        public ScriptedSource(IEnumerable<ScanEvent> events) => _events = events.ToList();

        public async IAsyncEnumerable<ScanEvent> ScanAsync([EnumeratorCancellation] CancellationToken ct = default)
        {
            foreach (var ev in _events)
            {
                ct.ThrowIfCancellationRequested();
                yield return ev;
                await Task.Yield();
            }
        }
    }

    private static List<ScanEvent> FinishedWith(params ScanItem[] items)
    {
        var events = new List<ScanEvent> { new ScanStarted(Guid.NewGuid(), DateTimeOffset.UnixEpoch, new[] { "rules" }) };
        foreach (var i in items) events.Add(new ScanItemFound(i));
        events.Add(new ScanProgressed(new ScanProgress(1, 1, items.Length, items.Length, items.Length, items.Sum(i => i.SizeAllocated))));
        events.Add(new ScanFinished(ScanResult.Create(items, DateTimeOffset.UnixEpoch, finishedAt: DateTimeOffset.UnixEpoch)));
        return events;
    }

    private static ScanViewModel ViewModelFor(List<ScanEvent> events, AppLanguage language = AppLanguage.English)
        => new(() => new ScriptedSource(events), dispatch: a => a(), language: language);

    [Fact]
    public async Task Scan_populates_items_totals_and_finished_state()
    {
        var items = new[]
        {
            Item(@"C:\Users\d\a", 2048, RiskTier.Safe, ToolId.ClaudeCode, ItemCategory.AiToolData),
            Item(@"C:\Users\d\b", 1024, RiskTier.Review, ToolId.Cursor, ItemCategory.BuildArtifact),
            Item(@"C:\Users\d\c", 512, RiskTier.Keep, ToolId.Cursor, ItemCategory.Worktree),
        };
        var vm = ViewModelFor(FinishedWith(items));

        await vm.RunScanAsync();

        Assert.False(vm.IsScanning);
        Assert.Equal(3, vm.VisibleItems.Count);
        Assert.Equal("Scan finished.", vm.StatusText);
        Assert.Contains("3 items", vm.TotalsSummary);
        Assert.Contains("Safe 1", vm.TotalsSummary);
        Assert.Contains("Review 1", vm.TotalsSummary);
        Assert.Contains("Keep 1", vm.TotalsSummary);
    }

    [Fact]
    public async Task Groups_cover_all_tools_and_categories()
    {
        var items = new[]
        {
            Item(@"C:\Users\d\a", 2048, RiskTier.Safe, ToolId.ClaudeCode, ItemCategory.AiToolData),
            Item(@"C:\Users\d\b", 1024, RiskTier.Review, ToolId.Cursor, ItemCategory.BuildArtifact),
        };
        var vm = ViewModelFor(FinishedWith(items));

        await vm.RunScanAsync();

        Assert.Contains(vm.Groups, g => g.Kind == SidebarGroupKind.All && g.Count == 2);
        Assert.Contains(vm.Groups, g => g.Kind == SidebarGroupKind.Tool && g.Key == "tool:claude-code");
        Assert.Contains(vm.Groups, g => g.Kind == SidebarGroupKind.Tool && g.Key == "tool:cursor");
        Assert.Contains(vm.Groups, g => g.Kind == SidebarGroupKind.Category && g.Key == "category:AiToolData");
        Assert.Contains(vm.Groups, g => g.Kind == SidebarGroupKind.Category && g.Key == "category:BuildArtifact");
    }

    [Fact]
    public async Task Selecting_a_tool_group_filters_the_list()
    {
        var items = new[]
        {
            Item(@"C:\Users\d\a", 2048, RiskTier.Safe, ToolId.ClaudeCode, ItemCategory.AiToolData),
            Item(@"C:\Users\d\b", 1024, RiskTier.Review, ToolId.Cursor, ItemCategory.BuildArtifact),
            Item(@"C:\Users\d\c", 512, RiskTier.Safe, ToolId.Cursor, ItemCategory.BuildArtifact),
        };
        var vm = ViewModelFor(FinishedWith(items));
        await vm.RunScanAsync();

        var cursor = vm.Groups.First(g => g.Key == "tool:cursor");
        vm.SelectedGroup = cursor;

        Assert.Equal(2, vm.VisibleItems.Count);
        Assert.All(vm.VisibleItems, r => Assert.Equal("Cursor", r.ToolDisplay));

        var all = vm.Groups.First(g => g.Kind == SidebarGroupKind.All);
        vm.SelectedGroup = all;
        Assert.Equal(3, vm.VisibleItems.Count);
    }

    [Fact]
    public async Task Cancelled_scan_sets_partial_state()
    {
        var items = new[] { Item(@"C:\Users\d\a", 2048, RiskTier.Safe, ToolId.ClaudeCode, ItemCategory.AiToolData) };
        var events = new List<ScanEvent>
        {
            new ScanStarted(Guid.NewGuid(), DateTimeOffset.UnixEpoch, new[] { "rules" }),
            new ScanItemFound(items[0]),
            new ScanCancelled(ScanResult.Create(items, DateTimeOffset.UnixEpoch, finishedAt: DateTimeOffset.UnixEpoch, wasCancelled: true)),
        };
        var vm = ViewModelFor(events);

        await vm.RunScanAsync();

        Assert.False(vm.IsScanning);
        Assert.Equal("Scan stopped. Results are partial.", vm.StatusText);
        Assert.Single(vm.VisibleItems);
    }

    [Fact]
    public async Task Language_toggle_relocalizes_labels_and_tiers()
    {
        var items = new[] { Item(@"C:\Users\d\a", 2048, RiskTier.Safe, ToolId.ClaudeCode, ItemCategory.AiToolData) };
        var vm = ViewModelFor(FinishedWith(items));
        await vm.RunScanAsync();

        Assert.Equal("Scan", vm.ScanButtonText);
        Assert.Equal("Safe", vm.VisibleItems[0].TierLabel);

        vm.ToggleLanguageCommand.Execute(null);

        Assert.Equal(AppLanguage.Vietnamese, vm.Language);
        Assert.Equal("Quét", vm.ScanButtonText);
        Assert.Equal("An toàn", vm.VisibleItems[0].TierLabel);
        Assert.Equal("Quét xong.", vm.StatusText);
    }

    [Fact]
    public async Task Warnings_are_surfaced()
    {
        var items = new[] { Item(@"C:\Users\d\a", 2048, RiskTier.Safe, ToolId.ClaudeCode, ItemCategory.AiToolData) };
        var events = FinishedWith(items);
        // Replace the finished event with one that carries a warning.
        events[^1] = new ScanFinished(ScanResult.Create(items, DateTimeOffset.UnixEpoch,
            warnings: new[] { new ScanWarning(ScanWarning.Kind.PermissionDenied, "denied") },
            finishedAt: DateTimeOffset.UnixEpoch));
        var vm = ViewModelFor(events);

        await vm.RunScanAsync();

        Assert.True(vm.HasWarnings);
        Assert.Equal(1, vm.WarningCount);
    }

    [Fact]
    public async Task Scan_command_blocked_while_scanning()
    {
        var items = new[] { Item(@"C:\Users\d\a", 2048, RiskTier.Safe, ToolId.ClaudeCode, ItemCategory.AiToolData) };
        var vm = ViewModelFor(FinishedWith(items));

        Assert.True(vm.ScanCommand.CanExecute(null));
        Assert.False(vm.StopCommand.CanExecute(null));

        await vm.RunScanAsync();

        // Back to idle after the scan completes.
        Assert.True(vm.ScanCommand.CanExecute(null));
        Assert.False(vm.StopCommand.CanExecute(null));
    }
}
