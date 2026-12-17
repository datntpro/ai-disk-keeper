using System.Runtime.CompilerServices;
using DiskKeeperApp.ViewModels;
using DiskKeeperApp.ViewModels.Cleanup;
using DiskKeeperApp.ViewModels.Scan;
using DiskKeeperCore.Cleanup;
using DiskKeeperCore.Model;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class ScanViewModelCleanupTests
{
    private static ScanItem Item(string path, RiskTier tier, ItemCategory category = ItemCategory.BuildArtifact, long size = 1024)
        => ScanItem.Create(path, System.IO.Path.GetFileName(path), new ToolId("test"), category, size, size, 1,
            DateTimeOffset.UnixEpoch, tier, "why", "rule." + path.GetHashCode());

    private sealed class ScriptedSource : IScanSource
    {
        private readonly IReadOnlyList<ScanItem> _items;
        public ScriptedSource(IReadOnlyList<ScanItem> items) => _items = items;
        public async IAsyncEnumerable<ScanEvent> ScanAsync([EnumeratorCancellation] CancellationToken ct = default)
        {
            yield return new ScanStarted(Guid.NewGuid(), DateTimeOffset.UnixEpoch, new[] { "rules" });
            foreach (var i in _items) yield return new ScanItemFound(i);
            yield return new ScanFinished(ScanResult.Create(_items, DateTimeOffset.UnixEpoch, finishedAt: DateTimeOffset.UnixEpoch));
            await Task.CompletedTask;
        }
    }

    private sealed class NoopCleanupSource : ICleanupSource
    {
        public CleanupPlan Plan(IReadOnlyList<ScanItem> items, SelectionMode mode, CancellationToken ct = default,
            IReadOnlySet<string>? bulkIds = null)
            => new(Guid.NewGuid(), DateTimeOffset.Now, Array.Empty<CleanupPlanEntry>());
        public CleanupReport Execute(CleanupPlan plan, Action<CleanupProgress>? progress = null, CancellationToken ct = default)
            => new(plan.Id, DateTimeOffset.Now, DateTimeOffset.Now, Array.Empty<CleanupItemResult>(), false, null);
        public IReadOnlyList<AuditRecord> ReadHistory() => Array.Empty<AuditRecord>();
    }

    private static readonly ScanItem[] Mixed =
    {
        Item(@"C:\u\a", RiskTier.Safe, size: 2048),
        Item(@"C:\u\b", RiskTier.Review, size: 1024),
        Item(@"C:\u\c", RiskTier.Keep, size: 512),
    };

    private static async Task<ScanViewModel> ScannedVm(ICleanupSource? cleanup)
    {
        var vm = new ScanViewModel(() => new ScriptedSource(Mixed), dispatch: a => a(),
            language: DiskKeeperApp.ViewModels.Localization.AppLanguage.English, cleanupSource: cleanup);
        await vm.RunScanAsync();
        return vm;
    }

    [Fact]
    public async Task SelectAllSafe_selects_only_the_safe_row_and_enables_clean()
    {
        var vm = await ScannedVm(new NoopCleanupSource());

        vm.SelectAllSafeCommand.Execute(null);

        Assert.Equal(1, vm.SelectionCount);
        var rows = vm.VisibleItems;
        Assert.True(rows.Single(r => r.Tier == RiskTier.Safe).IsSelected);
        Assert.False(rows.Single(r => r.Tier == RiskTier.Review).IsSelected);
        Assert.False(rows.Single(r => r.Tier == RiskTier.Keep).IsSelected);
        Assert.True(vm.CanClean);
        Assert.True(vm.CleanCommand.CanExecute(null));
    }

    [Fact]
    public async Task Scan_command_is_blocked_while_a_cleanup_is_active()
    {
        var vm = await ScannedVm(new NoopCleanupSource());
        Assert.True(vm.ScanCommand.CanExecute(null));

        vm.SelectAllSafeCommand.Execute(null);
        vm.CleanCommand.Execute(null);

        Assert.True(vm.Cleanup!.IsActive);
        Assert.False(vm.ScanCommand.CanExecute(null));

        vm.Cleanup.Dismiss();
        Assert.True(vm.ScanCommand.CanExecute(null));
    }

    [Fact]
    public async Task Review_row_can_be_ticked_individually_keep_cannot()
    {
        var vm = await ScannedVm(new NoopCleanupSource());
        var review = vm.VisibleItems.Single(r => r.Tier == RiskTier.Review);
        var keep = vm.VisibleItems.Single(r => r.Tier == RiskTier.Keep);

        review.IsSelected = true;
        keep.IsSelected = true;   // ignored: Keep is not selectable

        Assert.True(review.IsSelected);
        Assert.False(keep.IsSelected);
        Assert.False(keep.CanSelect);
        Assert.Equal(1, vm.SelectionCount);
    }

    [Fact]
    public async Task Clearing_selection_disables_clean()
    {
        var vm = await ScannedVm(new NoopCleanupSource());
        vm.SelectAllSafeCommand.Execute(null);
        Assert.True(vm.CanClean);

        vm.DeselectAllCommand.Execute(null);

        Assert.Equal(0, vm.SelectionCount);
        Assert.False(vm.CanClean);
    }

    [Fact]
    public async Task A_new_scan_clears_the_previous_selection()
    {
        var vm = await ScannedVm(new NoopCleanupSource());
        vm.SelectAllSafeCommand.Execute(null);
        Assert.Equal(1, vm.SelectionCount);

        await vm.RunScanAsync();   // rescan

        Assert.Equal(0, vm.SelectionCount);
    }

    [Fact]
    public async Task No_cleanup_source_means_cleanup_is_unavailable()
    {
        var vm = await ScannedVm(cleanup: null);
        Assert.False(vm.CleanupAvailable);
        Assert.Null(vm.Cleanup);
        Assert.Null(vm.History);
        vm.SelectAllSafeCommand.Execute(null);   // no source: selection action is inert
        Assert.False(vm.CanClean);
        Assert.False(vm.CleanCommand.CanExecute(null));
    }

    private sealed class ModeRecordingSource : ICleanupSource
    {
        public SelectionMode? LastMode;
        public IReadOnlySet<string>? LastBulkIds;
        /// <summary>Set once Plan() has recorded its arguments; tests await it instead of sleeping.</summary>
        public readonly TaskCompletionSource Planned = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public async Task WaitPlannedAsync()
        {
            var done = await Task.WhenAny(Planned.Task, Task.Delay(TimeSpan.FromSeconds(10)));
            Assert.True(done == Planned.Task, "Plan() was not called within 10 s");
        }
        public CleanupPlan Plan(IReadOnlyList<ScanItem> items, SelectionMode mode, CancellationToken ct = default,
            IReadOnlySet<string>? bulkIds = null)
        {
            LastMode = mode;
            LastBulkIds = bulkIds;
            Planned.TrySetResult();
            return new(Guid.NewGuid(), DateTimeOffset.Now, Array.Empty<CleanupPlanEntry>());
        }
        public CleanupReport Execute(CleanupPlan plan, Action<CleanupProgress>? progress = null, CancellationToken ct = default)
            => new(plan.Id, DateTimeOffset.Now, DateTimeOffset.Now, Array.Empty<CleanupItemResult>(), false, null);
        public IReadOnlyList<AuditRecord> ReadHistory() => Array.Empty<AuditRecord>();
    }

    [Fact]
    public async Task SelectAllSafe_then_clean_plans_in_Bulk_mode_but_hand_tick_is_Individual()
    {
        var src = new ModeRecordingSource();
        var vm = await ScannedVm(src);
        vm.SelectAllSafeCommand.Execute(null);
        vm.CleanCommand.Execute(null);
        await src.WaitPlannedAsync();
        Assert.Equal(SelectionMode.Bulk, src.LastMode);

        var src2 = new ModeRecordingSource();
        var vm2 = await ScannedVm(src2);
        vm2.VisibleItems.Single(r => r.Tier == RiskTier.Review).IsSelected = true;
        vm2.CleanCommand.Execute(null);
        await src2.WaitPlannedAsync();
        Assert.Equal(SelectionMode.Individual, src2.LastMode);
    }

    [Fact]
    public async Task Hand_tick_plus_SelectAllSafe_sends_only_the_bulk_subset_as_BulkIds()
    {
        var src = new ModeRecordingSource();
        var vm = await ScannedVm(src);
        vm.VisibleItems.Single(r => r.Tier == RiskTier.Review).IsSelected = true;
        vm.SelectAllSafeCommand.Execute(null);
        vm.CleanCommand.Execute(null);
        await src.WaitPlannedAsync();
        Assert.Equal(SelectionMode.Individual, src.LastMode);
        Assert.NotNull(src.LastBulkIds);
        var safeId = vm.VisibleItems.Single(r => r.Tier == RiskTier.Safe).Item.Id;
        Assert.Equal(new[] { safeId }, src.LastBulkIds!.ToArray());
    }

    /// <summary>Plan() cancels the flow from inside (as CancelPlanning would during the last walk) and still returns a result.</summary>
    private sealed class CancelsDuringPlanSource : ICleanupSource
    {
        public Action? OnPlan;
        public readonly TaskCompletionSource Returned = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public CleanupPlan Plan(IReadOnlyList<ScanItem> items, SelectionMode mode, CancellationToken ct = default,
            IReadOnlySet<string>? bulkIds = null)
        {
            OnPlan?.Invoke();
            Returned.TrySetResult();
            return new(Guid.NewGuid(), DateTimeOffset.Now, Array.Empty<CleanupPlanEntry>());   // ignores ct, like a walk past its last check
        }
        public CleanupReport Execute(CleanupPlan plan, Action<CleanupProgress>? progress = null, CancellationToken ct = default)
            => new(plan.Id, DateTimeOffset.Now, DateTimeOffset.Now, Array.Empty<CleanupItemResult>(), false, null);
        public IReadOnlyList<AuditRecord> ReadHistory() => Array.Empty<AuditRecord>();
    }

    [Fact]
    public async Task A_plan_that_returns_after_CancelPlanning_is_discarded_not_previewed()
    {
        var src = new CancelsDuringPlanSource();
        var vm = await ScannedVm(src);
        src.OnPlan = () => vm.Cleanup!.CancelPlanning();   // cancellation lands while the plan is still being produced
        vm.SelectAllSafeCommand.Execute(null);
        vm.CleanCommand.Execute(null);

        var done = await Task.WhenAny(src.Returned.Task, Task.Delay(TimeSpan.FromSeconds(10)));
        Assert.True(done == src.Returned.Task, "Plan() was not called within 10 s");
        // The dispatch is synchronous in tests, but the continuation after Task.Run runs on the pool: wait for Idle.
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (vm.Cleanup!.Stage == CleanupStage.Planning && DateTime.UtcNow < deadline) await Task.Delay(10);

        Assert.Equal(CleanupStage.Idle, vm.Cleanup.Stage);
        Assert.False(vm.Cleanup.IsPreviewing);
        Assert.Equal(0, vm.Cleanup.PreviewTrashRows.Count);
    }
}
