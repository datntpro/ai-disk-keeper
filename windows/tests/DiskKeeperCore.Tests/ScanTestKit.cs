using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using DiskKeeperCore.Scan;

namespace DiskKeeperCore.Tests;

/// <summary>Shared helpers for the filesystem-backed scanner tests: a temp tree, a collecting sink, a read-only check.</summary>
internal sealed class CollectingSink : IScanSink
{
    public readonly List<ScanItem> Items = new();
    public readonly List<ScanWarning> Warnings = new();

    public ValueTask ItemAsync(ScanItem item, CancellationToken ct) { Items.Add(item); return default; }
    public ValueTask WarningAsync(ScanWarning warning, CancellationToken ct) { Warnings.Add(warning); return default; }
    public ValueTask ProgressAsync(ScannerProgress progress, CancellationToken ct) => default;
}

internal static class ScanTestKit
{
    public static ScanContext Context(string home, string temp)
    {
        var env = WindowsEnvironment.FromProfile(home, temp);
        return new ScanContext(env, new ProtectedPaths(env), now: DateTimeOffset.Now);
    }

    public static ScanContext Context(WindowsEnvironment env)
        => new(env, new ProtectedPaths(env), now: DateTimeOffset.Now);

    public static void WriteFile(string path, int bytes)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllBytes(path, new byte[bytes]);
    }

    /// <summary>Snapshot of file lengths + mtimes under <paramref name="root"/>, optionally skipping <c>.git</c> metadata.</summary>
    public static Dictionary<string, (long Length, long Ticks)> Snapshot(string root, bool skipGit)
    {
        var map = new Dictionary<string, (long, long)>(StringComparer.OrdinalIgnoreCase);
        foreach (var f in Directory.EnumerateFiles(root, "*", SearchOption.AllDirectories))
        {
            if (skipGit && (f.Contains(@"\.git\", StringComparison.OrdinalIgnoreCase)
                || f.EndsWith(@"\.git", StringComparison.OrdinalIgnoreCase)))
                continue;
            var fi = new FileInfo(f);
            map[f] = (fi.Length, fi.LastWriteTimeUtc.Ticks);
        }
        return map;
    }

    public static void AssertUnchanged(
        Dictionary<string, (long Length, long Ticks)> before,
        Dictionary<string, (long Length, long Ticks)> after)
    {
        Xunit.Assert.Equal(before.Count, after.Count);
        foreach (var (path, meta) in before)
        {
            Xunit.Assert.True(after.TryGetValue(path, out var now), $"file vanished: {path}");
            Xunit.Assert.Equal(meta.Length, now.Length);
            Xunit.Assert.Equal(meta.Ticks, now.Ticks);
        }
    }
}
