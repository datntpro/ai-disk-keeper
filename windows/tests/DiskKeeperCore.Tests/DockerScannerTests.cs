using DiskKeeperCore.Git;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>Docker scanner: read-only. The WSL data disk is a Keep report item; the CLI lists reclaimable
/// images, volumes and build cache as virtual report-only items. Nothing is ever cleanable this round.</summary>
public class DockerScannerTests
{
    private sealed class CannedRunner : IProcessRunner
    {
        private readonly ProcessResult _result;
        public IReadOnlyList<string>? LastArguments;
        public CannedRunner(ProcessResult result) => _result = result;

        public ProcessResult Run(string executable, IReadOnlyList<string> arguments, string? workingDirectory,
            IReadOnlyDictionary<string, string>? extraEnvironment, TimeSpan timeout, CancellationToken ct)
        {
            LastArguments = arguments;
            return _result;
        }
    }

    private const string DfJson = """
    {
      "Images": [
        {"Repository":"<none>","Tag":"<none>","ID":"sha256:aaa1112223334445556667778889990001112223334445556667778889990001","Size":"150MB","Containers":"0"},
        {"Repository":"nginx","Tag":"latest","ID":"sha256:bbb222","Size":"200MB","Containers":"2"},
        {"Repository":"redis","Tag":"7","ID":"sha256:ccc333","Size":"120MB","Containers":"0"}
      ],
      "Containers": [],
      "Volumes": [
        {"Name":"mydata","Links":"0","Size":"50MB"},
        {"Name":"abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789","Links":"0","Size":"30MB"},
        {"Name":"inuse-vol","Links":"1","Size":"10MB"}
      ],
      "BuildCache": [
        {"ID":"x1","Size":"40MB","InUse":"false"},
        {"ID":"x2","Size":"5MB","InUse":"true"}
      ]
    }
    """;

    private static ScanContext Ctx()
    {
        var env = WindowsEnvironment.FromProfile(@"C:\Users\test", @"C:\Users\test\AppData\Local\Temp");
        return new ScanContext(env, new ProtectedPaths(env), DateTimeOffset.Parse("2026-11-30T12:00:00Z"));
    }

    [Fact]
    public async Task Cli_lists_unused_images_volumes_and_build_cache_as_report_only_virtual_items()
    {
        var runner = new CannedRunner(new ProcessResult(0, DfJson, "", TimedOut: false));
        var layout = new DockerWindowsLayout(Array.Empty<string>(), @"C:\docker.exe", enginePipeAvailable: true);
        var scanner = new DockerScanner(layout: _ => layout, runner: runner);
        var sink = new CollectingSink();

        await scanner.ScanAsync(Ctx(), sink, CancellationToken.None);

        Assert.All(sink.Items, i => Assert.Equal(ItemCategory.Docker, i.Category));
        Assert.All(sink.Items, i => Assert.Equal(ToolId.Docker, i.Tool));
        Assert.All(sink.Items, i => Assert.True(i.IsVirtual));
        Assert.All(sink.Items, i => Assert.Equal(CleanupKind.None, i.Cleanup.Kind));
        Assert.All(sink.Items, i => Assert.False(i.IsSelectable));       // report-only
        Assert.Equal(new[] { "system", "df", "-v", "--format", "{{json .}}" }, runner.LastArguments);

        // Two unused images (dangling + redis); nginx is in use (Containers=2) so it is skipped.
        var images = sink.Items.Where(i => i.RuleId == "docker.image").ToList();
        Assert.Equal(2, images.Count);
        Assert.Contains(images, i => i.DisplayName.StartsWith("<none>") && i.SizeAllocated == 150_000_000 && i.Tier == RiskTier.Review);
        Assert.Contains(images, i => i.DisplayName == "redis:7" && i.SizeAllocated == 120_000_000);

        // Unused named volume -> Keep; unused anonymous volume -> Review; linked volume skipped.
        var volumes = sink.Items.Where(i => i.RuleId == "docker.volume").ToList();
        Assert.Equal(2, volumes.Count);
        Assert.Contains(volumes, i => i.DisplayName == "mydata" && i.Tier == RiskTier.Keep && i.SizeAllocated == 50_000_000);
        Assert.Contains(volumes, i => i.Tier == RiskTier.Review && i.SizeAllocated == 30_000_000);

        // Build cache: only the not-in-use entry is reclaimable.
        var cache = Assert.Single(sink.Items, i => i.RuleId == "docker.buildcache");
        Assert.Equal(40_000_000, cache.SizeAllocated);
        Assert.Equal(RiskTier.Review, cache.Tier);
    }

    [Fact]
    public async Task Fixed_docker_items_carry_vietnamese_text_and_dynamic_ones_do_too()
    {
        var runner = new CannedRunner(new ProcessResult(0, DfJson, "", TimedOut: false));
        var layout = new DockerWindowsLayout(Array.Empty<string>(), @"C:\docker.exe", enginePipeAvailable: true);
        var sink = new CollectingSink();
        await new DockerScanner(layout: _ => layout, runner: runner).ScanAsync(Ctx(), sink, CancellationToken.None);

        var cache = Assert.Single(sink.Items, i => i.RuleId == "docker.buildcache");
        Assert.Equal(DockerScanner.BuildCacheTitleVi, cache.LocalizedTitle["vi"]);
        Assert.Equal("Docker build cache", cache.DisplayName);
        Assert.All(sink.Items, i => Assert.False(string.IsNullOrWhiteSpace(i.LocalizedExplanation.GetValueOrDefault("vi"))));
        // Images and named volumes are named after the object (repo:tag, volume name): no title translation.
        Assert.All(sink.Items.Where(i => i.RuleId == "docker.image"), i => Assert.Empty(i.LocalizedTitle));
        Assert.All(sink.Items.Where(i => i.RuleId == "docker.volume" && !i.DisplayName.StartsWith("anonymous")),
            i => Assert.Empty(i.LocalizedTitle));
        // An anonymous volume is named by the scanner ("anonymous volume (id)"), so it gets a Vietnamese title.
        var anon = Assert.Single(sink.Items, i => i.DisplayName.StartsWith("anonymous volume ("));
        Assert.StartsWith("Volume ẩn danh (", anon.LocalizedTitle["vi"]);
    }

    [Fact]
    public async Task No_cli_calls_when_engine_pipe_absent()
    {
        var runner = new CannedRunner(new ProcessResult(0, DfJson, "", TimedOut: false));
        var layout = new DockerWindowsLayout(Array.Empty<string>(), @"C:\docker.exe", enginePipeAvailable: false);
        var sink = new CollectingSink();

        await new DockerScanner(layout: _ => layout, runner: runner).ScanAsync(Ctx(), sink, CancellationToken.None);

        Assert.Null(runner.LastArguments);   // the engine was not reachable: no process launched
        Assert.Empty(sink.Items);
    }

    [Fact]
    public async Task Cli_failure_warns_and_emits_no_items()
    {
        var runner = new CannedRunner(new ProcessResult(1, "", "cannot connect", TimedOut: false));
        var layout = new DockerWindowsLayout(Array.Empty<string>(), @"C:\docker.exe", enginePipeAvailable: true);
        var sink = new CollectingSink();

        await new DockerScanner(layout: _ => layout, runner: runner).ScanAsync(Ctx(), sink, CancellationToken.None);

        Assert.Empty(sink.Items);
        Assert.Single(sink.Warnings, w => w.WarningKind == ScanWarning.Kind.ScannerFailed);
    }

    [WindowsOnlyFact]
    public async Task Stats_the_wsl_data_disk_as_a_keep_report_item()
    {
        string home = Path.Combine(Path.GetTempPath(), "adk-docker-" + Guid.NewGuid().ToString("N"));
        string temp = Path.Combine(home, "AppData", "Local", "Temp");
        string vhdx = Path.Combine(home, "AppData", "Local", "Docker", "wsl", "disk", "docker_data.vhdx");
        try
        {
            ScanTestKit.WriteFile(vhdx, 4096);
            var env = WindowsEnvironment.FromProfile(home, temp);
            var context = new ScanContext(env, new ProtectedPaths(env), DateTimeOffset.Now);
            var layout = new DockerWindowsLayout(new[] { vhdx }, cliExecutable: null, enginePipeAvailable: false);
            var sink = new CollectingSink();

            var before = ScanTestKit.Snapshot(home, skipGit: false);
            await new DockerScanner(layout: _ => layout).ScanAsync(context, sink, CancellationToken.None);
            var after = ScanTestKit.Snapshot(home, skipGit: false);

            var disk = Assert.Single(sink.Items);
            Assert.Equal("docker.disk", disk.RuleId);
            Assert.Equal(RiskTier.Keep, disk.Tier);
            Assert.Equal(DockerScanner.DiskTitleVi, disk.LocalizedTitle["vi"]);
            Assert.False(string.IsNullOrWhiteSpace(disk.LocalizedExplanation["vi"]));
            Assert.Equal(CleanupKind.None, disk.Cleanup.Kind);
            Assert.False(disk.IsVirtual);
            Assert.True(disk.SizeAllocated >= 4096);
            ScanTestKit.AssertUnchanged(before, after);
        }
        finally
        {
            try { Directory.Delete(home, recursive: true); } catch { /* best effort */ }
        }
    }

    [Theory]
    [InlineData("0B", 0L)]
    [InlineData("150MB", 150_000_000L)]
    [InlineData("1.753GB", 1_753_000_000L)]
    [InlineData("2kB", 2_000L)]
    [InlineData("", null)]
    [InlineData("garbage", null)]
    public void Docker_size_parses_si_units(string text, long? expected)
    {
        Assert.Equal(expected, DockerSize.ParseBytes(text));
    }
}
