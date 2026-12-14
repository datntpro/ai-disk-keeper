using DiskKeeperApp.ViewModels.Cleanup;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperCore.Cleanup;
using DiskKeeperCore.Model;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class CleanupHistoryViewModelTests
{
    private sealed class FakeSource : ICleanupSource
    {
        public List<AuditRecord> Records = new();
        public CleanupPlan Plan(IReadOnlyList<ScanItem> items, SelectionMode mode, CancellationToken ct = default,
            IReadOnlySet<string>? bulkIds = null)
            => throw new NotImplementedException();
        public CleanupReport Execute(CleanupPlan plan, Action<CleanupProgress>? progress = null, CancellationToken ct = default)
            => throw new NotImplementedException();
        public IReadOnlyList<AuditRecord> ReadHistory() => Records;
    }

    private static AuditRecord Rec(string path, string result, long bytes = 1024)
        => new() { Path = path, Result = result, Bytes = bytes, Method = "recycleBin", Tool = new ToolId("test") };

    [Fact]
    public void Empty_log_shows_empty_state()
    {
        var vm = new CleanupHistoryViewModel(new FakeSource());
        vm.EnsureLoaded();
        Assert.True(vm.IsEmpty);
        Assert.Empty(vm.Rows);
    }

    [Fact]
    public void Rows_and_summary_reflect_the_log()
    {
        var src = new FakeSource
        {
            Records = { Rec(@"C:\u\a", "trashed", 2048), Rec(@"C:\u\b", "skipped"), Rec(@"C:\u\c", "trashed") },
        };
        var vm = new CleanupHistoryViewModel(src);

        vm.Refresh();

        Assert.Equal(3, vm.Rows.Count);
        Assert.False(vm.IsEmpty);
        Assert.Contains("3", vm.SummaryText);   // 3 entries
        Assert.Contains("2", vm.SummaryText);   // 2 trashed
        Assert.Equal("Moved to the Recycle Bin", vm.Rows[0].ResultText);
    }

    [Fact]
    public void SetLanguage_relocalizes_result_text()
    {
        var src = new FakeSource { Records = { Rec(@"C:\u\a", "trashed") } };
        var vm = new CleanupHistoryViewModel(src, AppLanguage.English);
        vm.Refresh();
        Assert.Equal("Moved to the Recycle Bin", vm.Rows[0].ResultText);

        vm.SetLanguage(AppLanguage.Vietnamese);
        Assert.Equal("Đã vào Thùng rác", vm.Rows[0].ResultText);
    }
}
