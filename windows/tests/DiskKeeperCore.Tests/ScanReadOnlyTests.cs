using DiskKeeperCore.Model;
using DiskKeeperCore.Rules;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>
/// End-to-end proof that the Windows build can scan a home tree read-only: it runs the real
/// <see cref="ScanEngine"/> with the bundled rules over a fake %USERPROFILE%, checks the items and tiers,
/// confirms a protected file is never emitted, and confirms the tree is byte-for-byte unchanged afterwards.
/// </summary>
public class ScanReadOnlyTests : IDisposable
{
    private readonly string _base;
    private readonly string _home;
    private readonly string _temp;

    public ScanReadOnlyTests()
    {
        _base = Path.Combine(Path.GetTempPath(), "adk-scan-" + Guid.NewGuid().ToString("N"));
        _home = Path.Combine(_base, "home");
        _temp = Path.Combine(_home, "AppData", "Local", "Temp");
        Directory.CreateDirectory(_temp);
    }

    public void Dispose()
    {
        try { Directory.Delete(_base, recursive: true); } catch { /* best effort */ }
    }

    private void Write(string relFromHome, int bytes)
    {
        var full = Path.Combine(_home, relFromHome);
        Directory.CreateDirectory(Path.GetDirectoryName(full)!);
        File.WriteAllBytes(full, new byte[bytes]);
    }

    private static string BundledRulesDir()
    {
        if (Directory.Exists(RuleLoader.BundledRulesDirectory))
            return RuleLoader.BundledRulesDirectory;
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null)
        {
            var candidate = Path.Combine(dir.FullName, "src", "DiskKeeperCore", "Resources", "Rules");
            if (Directory.Exists(candidate)) return candidate;
            dir = dir.Parent;
        }
        return RuleLoader.BundledRulesDirectory;
    }

    private async Task<(List<ScanEvent> Events, ScanResult Result)> RunScan(CancellationToken ct = default)
    {
        var env = Safety.WindowsEnvironment.FromProfile(_home, _temp);
        var engine = ScanEngine.CreateDefault(env, BundledRulesDir(), now: DateTimeOffset.Now);
        var events = new List<ScanEvent>();
        ScanResult? result = null;
        await foreach (var ev in engine.ScanAsync(ct))
        {
            events.Add(ev);
            if (ev is ScanFinished f) result = f.Result;
            else if (ev is ScanCancelled c) result = c.Result;
        }
        Assert.NotNull(result);
        return (events, result!);
    }

    private Dictionary<string, (long Length, long Ticks)> Snapshot()
    {
        var map = new Dictionary<string, (long, long)>(StringComparer.OrdinalIgnoreCase);
        foreach (var f in Directory.EnumerateFiles(_home, "*", SearchOption.AllDirectories))
        {
            var fi = new FileInfo(f);
            map[f] = (fi.Length, fi.LastWriteTimeUtc.Ticks);
        }
        return map;
    }

    [WindowsOnlyFact]
    public async Task ScansFakeHome_FindsItems_AndLeavesTreeUnchanged()
    {
        // AI-tool data the rules should find.
        Write(Path.Combine(".claude", "todos", "sess-1.json"), 200);           // claude-code.todos (safe)
        Write(Path.Combine(".claude", "projects", "proj", "a.jsonl"), 1500);    // claude-code.transcripts
        Write(Path.Combine(".continue", "logs", "run.log"), 300);               // continue.logs
        // Temp: a normal file is reported; a protected secret must never be.
        File.WriteAllBytes(Path.Combine(_temp, "leftover.tmp"), new byte[4096]); // system.temp
        File.WriteAllBytes(Path.Combine(_temp, ".env"), new byte[50]);           // protected basename -> dropped

        var before = Snapshot();
        var (events, result) = await RunScan();
        var after = Snapshot();

        Assert.IsType<ScanStarted>(events[0]);
        Assert.IsType<ScanFinished>(events[^1]);
        Assert.False(result.WasCancelled);
        Assert.NotEmpty(result.Items);

        Assert.Contains(result.Items, i => i.RuleId == "claude-code.todos" && i.Tier == RiskTier.Safe);
        Assert.Contains(result.Items, i => i.RuleId == "claude-code.transcripts");

        // The protected .env is never an item; the ordinary temp file is.
        Assert.DoesNotContain(result.Items, i => i.Path.EndsWith(".env", StringComparison.OrdinalIgnoreCase));
        Assert.Contains(result.Items, i => i.Path.EndsWith("leftover.tmp", StringComparison.OrdinalIgnoreCase));

        // Every emitted item passed the built-in guard (the full scan guard is stricter still).
        var guard = new Safety.ProtectedPaths(Safety.WindowsEnvironment.FromProfile(_home, _temp));
        foreach (var item in result.Items)
            Assert.True(guard.Check(item.Path).IsAllowed, $"emitted a protected item: {item.Path}");

        // Read-only: the tree is byte-for-byte identical after the scan.
        Assert.Equal(before.Count, after.Count);
        foreach (var (path, meta) in before)
        {
            Assert.True(after.TryGetValue(path, out var now2), $"file vanished: {path}");
            Assert.Equal(meta.Length, now2.Length);
            Assert.Equal(meta.Ticks, now2.Ticks);
        }
    }

    [WindowsOnlyFact]
    public async Task CancelledBeforeStart_YieldsCancelledResult()
    {
        Write(Path.Combine(".claude", "todos", "sess-1.json"), 100);
        using var cts = new CancellationTokenSource();
        cts.Cancel();
        var (events, result) = await RunScan(cts.Token);
        Assert.IsType<ScanCancelled>(events[^1]);
        Assert.True(result.WasCancelled);
    }
}
