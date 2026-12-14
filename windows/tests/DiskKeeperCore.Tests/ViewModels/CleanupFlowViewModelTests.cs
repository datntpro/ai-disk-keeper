using DiskKeeperApp.ViewModels.Cleanup;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperCore.Cleanup;
using DiskKeeperCore.Model;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class CleanupFlowViewModelTests
{
    private static ScanItem Item(string path, RiskTier tier = RiskTier.Safe, long size = 1024)
        => ScanItem.Create(path, System.IO.Path.GetFileName(path), new ToolId("test"), ItemCategory.BuildArtifact,
            size, size, 1, DateTimeOffset.UnixEpoch, tier, "why", "rule." + path.GetHashCode());

    /// <summary>A scripted cleanup source: returns plans/reports we build by hand, independent of any filesystem.</summary>
    private sealed class FakeSource : ICleanupSource
    {
        public Func<IReadOnlyList<ScanItem>, SelectionMode, CleanupPlan>? OnPlan;
        public Func<CleanupPlan, Action<CleanupProgress>?, CancellationToken, CleanupReport>? OnExecute;
        public List<AuditRecord> History = new();
        public int PlanCalls, ExecuteCalls;
        public List<IReadOnlySet<string>?> BulkIdsSeen = new();
        public Func<CancellationToken, CleanupPlan?>? OnPlanCt;

        public CleanupPlan Plan(IReadOnlyList<ScanItem> items, SelectionMode mode, CancellationToken ct = default,
            IReadOnlySet<string>? bulkIds = null)
        {
            PlanCalls++;
            BulkIdsSeen.Add(bulkIds);
            if (OnPlanCt?.Invoke(ct) is { } custom) return custom;
            return OnPlan?.Invoke(items, mode) ?? PlanWith(items, allExecutable: true);
        }

        public CleanupReport Execute(CleanupPlan plan, Action<CleanupProgress>? progress = null, CancellationToken ct = default)
        {
            ExecuteCalls++;
            return OnExecute?.Invoke(plan, progress, ct) ?? throw new InvalidOperationException("no OnExecute");
        }

        public IReadOnlyList<AuditRecord> ReadHistory() => History;
    }

    private static CleanupPlan PlanWith(IReadOnlyList<ScanItem> items, bool allExecutable)
    {
        var entries = items.Select(i => new CleanupPlanEntry(
            i, CleanupAction.Trash,
            allExecutable ? Array.Empty<CleanupBlocker>() : new[] { CleanupBlocker.KeepTier },
            null)).ToList();
        return new CleanupPlan(Guid.NewGuid(), DateTimeOffset.Now, entries);
    }

    private static CleanupReport ReportTrashingAll(CleanupPlan plan)
    {
        var results = plan.Entries.Select(e => new CleanupItemResult(
            e.Item.Id, e.Item.Path, e.Item.SizeAllocated, e.Action,
            e.IsExecutable ? new CleanupOutcome.Trashed(e.Item.Path + @"\$r") : new CleanupOutcome.Skipped(e.Blockers),
            DateTimeOffset.Now)).ToList();
        return new CleanupReport(plan.Id, DateTimeOffset.Now, DateTimeOffset.Now, results, false, null);
    }

    private static CleanupFlowViewModel Flow(FakeSource src, AppLanguage lang = AppLanguage.English)
        => new(src, dispatch: a => a(), language: lang);

    [Fact]
    public async Task Review_moves_to_previewing_with_rows_and_totals()
    {
        var src = new FakeSource { OnPlan = (items, _) => PlanWith(items, allExecutable: true) };
        var vm = Flow(src);

        await vm.ReviewAsync(new[] { Item(@"C:\u\a", size: 2048), Item(@"C:\u\b", size: 1024) });

        Assert.Equal(CleanupStage.Previewing, vm.Stage);
        Assert.True(vm.IsActive);
        Assert.Equal(2, vm.PreviewTrashRows.Count);
        Assert.Empty(vm.PreviewBlockedRows);
        Assert.Equal(2, vm.ExecutableCount);
        Assert.True(vm.ConfirmCommand.CanExecute(null));
    }

    [Fact]
    public async Task Confirm_executes_once_and_shows_results()
    {
        var src = new FakeSource
        {
            OnPlan = (items, _) => PlanWith(items, allExecutable: true),
            OnExecute = (plan, progress, _) => { progress?.Invoke(new CleanupProgress(1, 1, @"C:\u\a")); return ReportTrashingAll(plan); },
        };
        var vm = Flow(src);
        await vm.ReviewAsync(new[] { Item(@"C:\u\a") });

        await vm.ConfirmAsync();

        Assert.Equal(CleanupStage.Finished, vm.Stage);
        Assert.Equal(1, src.ExecuteCalls);
        Assert.Single(vm.ResultRows);
        Assert.Equal("trashed", vm.ResultRows[0].Kind);
        Assert.Contains("1", vm.ResultSummaryText);
    }

    [Fact]
    public async Task Blocked_only_selection_cannot_be_confirmed()
    {
        var src = new FakeSource { OnPlan = (items, _) => PlanWith(items, allExecutable: false) };
        var vm = Flow(src);

        await vm.ReviewAsync(new[] { Item(@"C:\u\a") });

        Assert.Equal(CleanupStage.Previewing, vm.Stage);
        Assert.Equal(0, vm.ExecutableCount);
        Assert.Equal(1, vm.BlockedCount);
        Assert.Single(vm.PreviewBlockedRows);
        Assert.False(vm.ConfirmCommand.CanExecute(null));

        await vm.ConfirmAsync();                       // guarded no-op
        Assert.Equal(0, src.ExecuteCalls);
        Assert.Equal(CleanupStage.Previewing, vm.Stage);
    }

    [Fact]
    public async Task Expired_plan_replans_and_requires_a_second_confirm()
    {
        bool firstExecute = true;
        var src = new FakeSource
        {
            OnPlan = (items, _) => PlanWith(items, allExecutable: true),
            OnExecute = (plan, _, _) =>
            {
                if (firstExecute) { firstExecute = false; throw new CleanupException(CleanupErrorKind.PlanExpired); }
                return ReportTrashingAll(plan);
            },
        };
        var vm = Flow(src);
        await vm.ReviewAsync(new[] { Item(@"C:\u\a") });

        await vm.ConfirmAsync();   // execute throws expired -> re-plan, notice shown

        Assert.Equal(CleanupStage.Previewing, vm.Stage);
        Assert.True(vm.HasNotice);
        Assert.Equal(2, src.PlanCalls);

        await vm.ConfirmAsync();   // second confirm succeeds
        Assert.Equal(CleanupStage.Finished, vm.Stage);
    }

    [Fact]
    public async Task Audit_log_unavailable_fails_without_running()
    {
        var src = new FakeSource
        {
            OnPlan = (items, _) => PlanWith(items, allExecutable: true),
            OnExecute = (_, _, _) => throw new CleanupException(CleanupErrorKind.AuditLogUnavailable, "cannot open"),
        };
        var vm = Flow(src);
        await vm.ReviewAsync(new[] { Item(@"C:\u\a") });

        await vm.ConfirmAsync();

        Assert.Equal(CleanupStage.Failed, vm.Stage);
        Assert.True(vm.HasAuditFailure);
    }

    [Fact]
    public async Task Dismiss_returns_to_idle()
    {
        var src = new FakeSource { OnPlan = (items, _) => PlanWith(items, allExecutable: true) };
        var vm = Flow(src);
        await vm.ReviewAsync(new[] { Item(@"C:\u\a") });

        vm.Dismiss();

        Assert.Equal(CleanupStage.Idle, vm.Stage);
        Assert.False(vm.IsActive);
        Assert.Empty(vm.PreviewTrashRows);
    }

    [Fact]
    public async Task SetLanguage_relocalizes_preview()
    {
        var src = new FakeSource { OnPlan = (items, _) => PlanWith(items, allExecutable: true) };
        var vm = Flow(src);
        await vm.ReviewAsync(new[] { Item(@"C:\u\a") });

        Assert.Equal("Review before cleaning", vm.PreviewTitle);
        vm.SetLanguage(AppLanguage.Vietnamese);
        Assert.Equal("Xem lại trước khi dọn", vm.PreviewTitle);
    }

    private static CleanupReport ReportSkippingAll(CleanupPlan plan)
    {
        var results = plan.Entries.Select(e => new CleanupItemResult(
            e.Item.Id, e.Item.Path, e.Item.SizeAllocated, e.Action,
            new CleanupOutcome.Skipped(new[] { CleanupBlocker.InUse("node.exe", 7) }),
            DateTimeOffset.Now)).ToList();
        return new CleanupReport(plan.Id, DateTimeOffset.Now, DateTimeOffset.Now, results, false, null);
    }

    [Fact]
    public async Task All_skipped_run_is_not_presented_as_success()
    {
        var src = new FakeSource { OnExecute = (plan, _, _) => ReportSkippingAll(plan) };
        var vm = Flow(src);
        await vm.ReviewAsync(new[] { Item(@"C:\u\a"), Item(@"C:\u\b") });
        await vm.ConfirmAsync();

        Assert.Equal(CleanupStage.Finished, vm.Stage);
        Assert.True(vm.IsAllSkipped);
        Assert.False(vm.HasTrashed);
        Assert.Equal("Nothing was cleaned", vm.ResultTitle);
        Assert.NotEqual("Cleanup finished", vm.ResultTitle);
        Assert.Equal(0, vm.FreedBytes);

        vm.SetLanguage(AppLanguage.Vietnamese);
        Assert.Equal("Không có mục nào được dọn", vm.ResultTitle);
    }

    [Fact]
    public async Task Run_that_trashed_something_is_still_a_success()
    {
        var src = new FakeSource { OnExecute = (plan, _, _) => ReportTrashingAll(plan) };
        var vm = Flow(src);
        await vm.ReviewAsync(new[] { Item(@"C:\u\a") });
        await vm.ConfirmAsync();

        Assert.False(vm.IsAllSkipped);
        Assert.True(vm.HasTrashed);
        Assert.Equal("Cleanup finished", vm.ResultTitle);
    }

    [Fact]
    public async Task Mixed_run_is_a_success_and_counts_both()
    {
        var src = new FakeSource
        {
            OnExecute = (plan, _, _) =>
            {
                var results = plan.Entries.Select((e, i) => new CleanupItemResult(
                    e.Item.Id, e.Item.Path, e.Item.SizeAllocated, e.Action,
                    i == 0 ? new CleanupOutcome.Trashed(e.Item.Path + @"\$r")
                           : new CleanupOutcome.Skipped(new[] { CleanupBlocker.InUse("node.exe", 7) }),
                    DateTimeOffset.Now)).ToList();
                return new CleanupReport(plan.Id, DateTimeOffset.Now, DateTimeOffset.Now, results, false, null);
            },
        };
        var vm = Flow(src);
        await vm.ReviewAsync(new[] { Item(@"C:\u\a"), Item(@"C:\u\b") });
        await vm.ConfirmAsync();

        Assert.False(vm.IsAllSkipped);
        Assert.True(vm.HasTrashed);
        Assert.Equal("Cleanup finished", vm.ResultTitle);
        Assert.Contains("Moved 1", vm.ResultSummaryText);
        Assert.Contains("Skipped 1", vm.ResultSummaryText);
    }

    [Fact]
    public async Task Replan_after_expiry_passes_the_same_bulk_ids_and_a_private_copy()
    {
        bool first = true;
        var src = new FakeSource
        {
            OnExecute = (plan, _, _) =>
            {
                if (first) { first = false; throw new CleanupException(CleanupErrorKind.PlanExpired); }
                return ReportTrashingAll(plan);
            },
        };
        var vm = Flow(src);
        var ids = new HashSet<string> { "x" };
        await vm.ReviewAsync(new[] { Item(@"C:\u\a") }, SelectionMode.Individual, ids);
        ids.Add("mutated-by-caller");
        await vm.ConfirmAsync();
        Assert.Equal(2, src.BulkIdsSeen.Count);
        Assert.Equal(new[] { "x" }, src.BulkIdsSeen[0]!.ToArray());
        Assert.Equal(new[] { "x" }, src.BulkIdsSeen[1]!.ToArray());
    }

    [Fact]
    public async Task Cancelling_planning_returns_to_Idle_not_Failed()
    {
        var started = new ManualResetEventSlim();
        var src = new FakeSource
        {
            OnPlanCt = ct => { started.Set(); ct.WaitHandle.WaitOne(5000); ct.ThrowIfCancellationRequested(); return null; },
        };
        var vm = Flow(src);
        var task = vm.ReviewAsync(new[] { Item(@"C:\u\a") });
        Assert.True(started.Wait(5000));
        vm.CancelPlanning();
        await task;
        Assert.Equal(CleanupStage.Idle, vm.Stage);
        Assert.False(vm.IsFailed);
    }

    [Fact]
    public async Task Dismiss_during_planning_cancels_the_plan_token()
    {
        var started = new ManualResetEventSlim();
        CancellationToken seen = default;
        var src = new FakeSource
        {
            OnPlanCt = ct => { seen = ct; started.Set(); ct.WaitHandle.WaitOne(5000); ct.ThrowIfCancellationRequested(); return null; },
        };
        var vm = Flow(src);
        var task = vm.ReviewAsync(new[] { Item(@"C:\u\a") });
        Assert.True(started.Wait(5000));
        vm.Dismiss();
        await task;
        Assert.True(seen.IsCancellationRequested);
        Assert.Equal(CleanupStage.Idle, vm.Stage);
    }
}
