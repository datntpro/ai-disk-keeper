using DiskKeeperCore.Model;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>Build-artifact discovery over a fake home: attribution to a project, stray artifacts skipped, read-only.</summary>
public class ArtifactScannerTests : IDisposable
{
    private readonly string _base;
    private readonly string _home;
    private readonly string _temp;

    public ArtifactScannerTests()
    {
        _base = Path.Combine(Path.GetTempPath(), "adk-artifact-" + Guid.NewGuid().ToString("N"));
        _home = Path.Combine(_base, "home");
        _temp = Path.Combine(_home, "AppData", "Local", "Temp");
        Directory.CreateDirectory(_temp);
    }

    public void Dispose()
    {
        try { Directory.Delete(_base, recursive: true); } catch { /* best effort */ }
    }

    private async Task<CollectingSink> Run()
    {
        var context = ScanTestKit.Context(_home, _temp);
        var sink = new CollectingSink();
        await new ArtifactScanner(new[] { _home }).ScanAsync(context, sink, CancellationToken.None);
        return sink;
    }

    [WindowsOnlyFact]
    public async Task Finds_artifacts_in_projects_and_skips_stray_ones()
    {
        // A node project with node_modules.
        ScanTestKit.WriteFile(Path.Combine(_home, "proj", "package.json"), 20);
        ScanTestKit.WriteFile(Path.Combine(_home, "proj", "src", "main.js"), 100);
        ScanTestKit.WriteFile(Path.Combine(_home, "proj", "node_modules", "dep", "index.js"), 4096);
        // A nested rust project with target/.
        ScanTestKit.WriteFile(Path.Combine(_home, "proj", "crate", "Cargo.toml"), 30);
        ScanTestKit.WriteFile(Path.Combine(_home, "proj", "crate", "target", "debug", "app.bin"), 8192);
        // A stray dist/ with no project marker: must be ignored.
        ScanTestKit.WriteFile(Path.Combine(_home, "loose", "dist", "bundle.js"), 2048);

        var before = ScanTestKit.Snapshot(_home, skipGit: false);
        var sink = await Run();
        var after = ScanTestKit.Snapshot(_home, skipGit: false);

        Assert.All(sink.Items, i => Assert.Equal(ItemCategory.BuildArtifact, i.Category));
        Assert.All(sink.Items, i => Assert.Equal(RiskTier.Safe, i.Tier));
        // Report-only in v3: no cleanup path attached.
        Assert.All(sink.Items, i => Assert.False(i.IsSelectable));

        var node = Assert.Single(sink.Items, i => i.DisplayName == "node_modules");
        Assert.EndsWith("proj", node.Project!.Id, StringComparison.OrdinalIgnoreCase);
        Assert.True(node.SizeAllocated >= 4096);

        var target = Assert.Single(sink.Items, i => i.DisplayName == "target");
        Assert.EndsWith("crate", target.Project!.Id, StringComparison.OrdinalIgnoreCase);

        Assert.DoesNotContain(sink.Items, i => i.DisplayName == "dist");

        ScanTestKit.AssertUnchanged(before, after);
    }
}
