using DiskKeeperApp.ViewModels;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Presentation;
using DiskKeeperApp.ViewModels.Scan;
using DiskKeeperApp.ViewModels.Settings;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class FirstRunDetailExplorerTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "adk-settings-" + Guid.NewGuid().ToString("N"));

    public void Dispose()
    {
        try { Directory.Delete(_dir, recursive: true); } catch { /* best effort */ }
    }

    private string SettingsPath => Path.Combine(_dir, "nested", "settings.json");

    private sealed class EmptySource : IScanSource
    {
        public async IAsyncEnumerable<ScanEvent> ScanAsync([System.Runtime.CompilerServices.EnumeratorCancellation] CancellationToken ct = default)
        {
            await Task.Yield();
            yield return new ScanFinished(ScanResult.Create(Array.Empty<ScanItem>(), DateTimeOffset.UnixEpoch, finishedAt: DateTimeOffset.UnixEpoch));
        }
    }

    private static ScanItem Item(string path)
        => ScanItem.Create(path, Path.GetFileName(path), ToolId.Codex, ItemCategory.AiToolData, 10, 10, 1,
            DateTimeOffset.UnixEpoch, RiskTier.Safe, "why", "rule.x");

    // --- settings store ---

    [Fact]
    public void Settings_round_trip_creates_the_folder()
    {
        var store = new AppSettingsStore(SettingsPath);
        Assert.False(store.Load().FirstRunCompleted);
        Assert.True(store.Save(new AppSettings { FirstRunCompleted = true }));
        Assert.True(new AppSettingsStore(SettingsPath).Load().FirstRunCompleted);
    }

    [Theory]
    [InlineData("")]
    [InlineData("{ not json")]
    [InlineData("null")]
    [InlineData("[1,2]")]
    public void Corrupt_settings_fall_back_to_first_run(string content)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(SettingsPath)!);
        File.WriteAllText(SettingsPath, content);
        Assert.False(new AppSettingsStore(SettingsPath).Load().FirstRunCompleted);
    }

    [Fact]
    public void Unwritable_settings_path_reports_false_and_does_not_throw()
    {
        Directory.CreateDirectory(_dir);
        var blocker = Path.Combine(_dir, "file");
        File.WriteAllText(blocker, "x");
        Assert.False(new AppSettingsStore(Path.Combine(blocker, "settings.json")).Save(new AppSettings()));
    }

    // --- view-model: first run ---

    [Fact]
    public void First_run_shows_until_dismissed_then_stays_dismissed()
    {
        var store = new AppSettingsStore(SettingsPath);
        var vm = new ScanViewModel(() => new EmptySource(), settings: store);
        Assert.True(vm.ShowFirstRun);
        vm.DismissFirstRunCommand.Execute(null);
        Assert.False(vm.ShowFirstRun);
        Assert.False(new ScanViewModel(() => new EmptySource(), settings: store).ShowFirstRun);
    }

    [Fact]
    public void Corrupt_settings_show_first_run_again()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(SettingsPath)!);
        File.WriteAllText(SettingsPath, "garbage");
        Assert.True(new ScanViewModel(() => new EmptySource(), settings: new AppSettingsStore(SettingsPath)).ShowFirstRun);
    }

    [Fact]
    public void Without_a_settings_store_there_is_no_first_run_panel()
        => Assert.False(new ScanViewModel(() => new EmptySource()).ShowFirstRun);

    [Fact]
    public async Task Starting_a_scan_dismisses_the_first_run_panel_and_shows_the_scan_content()
    {
        var vm = new ScanViewModel(() => new EmptySource(), settings: new AppSettingsStore(SettingsPath));
        Assert.True(vm.ShowFirstRun);
        Assert.False(vm.ShowScanContent);
        await vm.RunScanAsync();
        Assert.False(vm.ShowFirstRun);
        Assert.True(vm.ShowScanContent);
    }

    [Fact]
    public void Dismissing_keeps_other_settings_values()
    {
        var store = new AppSettingsStore(SettingsPath);
        store.Save(new AppSettings());
        var vm = new ScanViewModel(() => new EmptySource(), settings: store);
        vm.DismissFirstRunCommand.Execute(null);
        Assert.True(store.Load().FirstRunCompleted);
    }

    // --- legend ---

    [Fact]
    public void Legend_lists_all_three_tiers_in_both_languages()
    {
        foreach (var lang in new[] { AppLanguage.English, AppLanguage.Vietnamese })
        {
            var s = Strings.For(lang);
            var legend = TierLegend.Build(s);
            Assert.Equal(new[] { RiskTier.Safe, RiskTier.Review, RiskTier.Keep }, legend.Select(e => e.Tier));
            Assert.All(legend, e =>
            {
                Assert.False(string.IsNullOrWhiteSpace(e.LongText));
                Assert.NotEqual(e.LongText, e.ShortText);
            });
        }
        Assert.Equal("An toàn", TierLegend.Build(Strings.For(AppLanguage.Vietnamese))[0].Label);
    }

    [Fact]
    public void New_keys_exist_in_both_languages()
    {
        var keys = new[]
        {
            "firstRun.title", "firstRun.intro", "firstRun.point.scan", "firstRun.point.preview", "firstRun.point.trash",
            "firstRun.point.keep", "firstRun.tiers", "firstRun.start", "firstRun.dismiss", "legend.button", "legend.title",
            "detail.title", "detail.path", "detail.size", "detail.tier", "detail.tool", "detail.category", "detail.why",
            "detail.explorer", "detail.virtual", "detail.explorerFailed", "detail.none",
        };
        var en = Strings.For(AppLanguage.English);
        var vi = Strings.For(AppLanguage.Vietnamese);
        foreach (var k in keys)
        {
            Assert.NotEqual(k, en[k]);
            Assert.NotEqual(k, vi[k]);
            Assert.NotEqual(en[k], vi[k]);
        }
    }

    // --- detail pane + Explorer ---

    [Fact]
    public async Task Selected_row_drives_the_detail_pane_and_opens_explorer()
    {
        string? revealed = null;
        var vm = new ScanViewModel(() => new ItemSource(Item(@"C:\Users\d\.codex\cache one")), reveal: p => { revealed = p; return true; });
        await vm.RunScanAsync();
        Assert.False(vm.HasSelectedRow);
        Assert.False(vm.OpenInExplorerCommand.CanExecute(null));

        vm.SelectedRow = vm.VisibleItems[0];
        Assert.True(vm.HasSelectedRow);
        Assert.True(vm.OpenInExplorerCommand.CanExecute(null));
        vm.OpenInExplorerCommand.Execute(null);
        Assert.Equal(@"C:\Users\d\.codex\cache one", revealed);
        Assert.Equal(string.Empty, vm.DetailMessage);
    }

    [Fact]
    public async Task Failed_reveal_shows_a_localized_message()
    {
        var vm = new ScanViewModel(() => new ItemSource(Item(@"C:\Users\d\x")), language: AppLanguage.Vietnamese, reveal: _ => false);
        await vm.RunScanAsync();
        vm.SelectedRow = vm.VisibleItems[0];
        vm.OpenInExplorerCommand.Execute(null);
        Assert.Equal(Strings.For(AppLanguage.Vietnamese)["detail.explorerFailed"], vm.DetailMessage);
    }

    [Fact]
    public async Task Virtual_item_cannot_be_opened_in_explorer()
    {
        var called = false;
        var vm = new ScanViewModel(() => new ItemSource(Item(VirtualItemPath.Make("docker", "image", "abc"))), reveal: _ => called = true);
        await vm.RunScanAsync();
        vm.SelectedRow = vm.VisibleItems[0];
        Assert.False(vm.CanOpenInExplorer);
        Assert.True(vm.HasExplorerUnavailableNote);
        vm.OpenInExplorerCommand.Execute(null);
        Assert.False(called);
    }

    private sealed class ItemSource : IScanSource
    {
        private readonly ScanItem _item;
        public ItemSource(ScanItem item) => _item = item;
        public async IAsyncEnumerable<ScanEvent> ScanAsync([System.Runtime.CompilerServices.EnumeratorCancellation] CancellationToken ct = default)
        {
            await Task.Yield();
            yield return new ScanItemFound(_item);
            yield return new ScanFinished(ScanResult.Create(new[] { _item }, DateTimeOffset.UnixEpoch, finishedAt: DateTimeOffset.UnixEpoch));
        }
    }

    [Theory]
    [InlineData(@"C:\Users\d\My Cache\a b.json")]
    [InlineData(@"D:\x")]
    [InlineData(@"C:\Users\d\a,b\c,d.txt")]
    [InlineData(@"C:\Users\d\-rf\--select")]
    [InlineData(@"\\?\C:\Users\d\x")]
    [InlineData("//server/share/dir/file")]
    [InlineData(@"\\server\share\dir, with comma")]
    public void Explorer_arguments_are_one_quoted_select_argument_with_the_raw_path(string path)
    {
        var info = ExplorerReveal.BuildStartInfo(path)!;
        Assert.EndsWith("explorer.exe", info.FileName, StringComparison.OrdinalIgnoreCase);
        Assert.Equal("/select,\"" + path + "\"", info.Arguments);
        Assert.Empty(info.ArgumentList);
        Assert.False(info.UseShellExecute);
    }

    [Fact]
    public void Explorer_accepts_a_path_over_260_characters_and_quotes_it_whole()
    {
        var path = @"C:\" + new string('a', 150) + @"\" + new string('b', 150) + ",c";
        Assert.True(path.Length > 260);
        Assert.Equal("/select,\"" + path + "\"", ExplorerReveal.BuildStartInfo(path)!.Arguments);
    }

    [Theory]
    [InlineData("-x")]
    [InlineData("/select,C:\\a")]
    [InlineData("--help")]
    public void Explorer_refuses_switch_like_relative_paths(string path)
    {
        Assert.False(ExplorerReveal.CanReveal(path));
        Assert.Null(ExplorerReveal.BuildStartInfo(path));
    }

    [Fact]
    public void Explorer_doubles_a_trailing_backslash_so_it_cannot_escape_the_closing_quote()
        => Assert.Equal("\"C:\\\\\"", ExplorerReveal.BuildStartInfo(@"C:\", select: false)!.Arguments);

    [Fact]
    public void Explorer_folder_mode_passes_just_the_quoted_path()
        => Assert.Equal("\"C:\\Users\\d, x\"", ExplorerReveal.BuildStartInfo(@"C:\Users\d, x", select: false)!.Arguments);

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("relative\\path")]
    [InlineData("C:\\a\"b")]
    [InlineData("C:\\a\nb")]
    public void Explorer_refuses_unsafe_paths(string? path)
    {
        Assert.False(ExplorerReveal.CanReveal(path));
        Assert.Null(ExplorerReveal.BuildStartInfo(path));
        Assert.False(ExplorerReveal.Reveal(path));
    }

    [Fact]
    public void Explorer_refuses_virtual_paths()
    {
        var path = VirtualItemPath.Make("docker", "volume", "v1");
        Assert.False(ExplorerReveal.CanReveal(path));
        Assert.Null(ExplorerReveal.BuildStartInfo(path));
    }
}

public class SettingsHardeningTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "adk-settings2-" + Guid.NewGuid().ToString("N"));
    public void Dispose() { try { Directory.Delete(_dir, true); } catch { } }

    [Fact]
    public void Oversized_settings_file_reads_as_defaults()
    {
        Directory.CreateDirectory(_dir);
        var path = Path.Combine(_dir, "settings.json");
        File.WriteAllText(path, "{\"FirstRunCompleted\":true,\"pad\":\"" + new string('x', AppSettingsStore.MaxBytes) + "\"}");
        Assert.False(new AppSettingsStore(path).Load().FirstRunCompleted);
    }

    [Fact]
    public void Settings_file_held_open_for_reading_by_another_process_still_loads()
    {
        Directory.CreateDirectory(_dir);
        var path = Path.Combine(_dir, "settings.json");
        File.WriteAllText(path, "{\"FirstRunCompleted\":true}");
        using var other = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
        Assert.True(new AppSettingsStore(path).Load().FirstRunCompleted);
    }
}
