using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>The in-use adjuster lowers held or just-modified items to Keep, never raises a tier, and
/// fails soft (a warning, nothing marked) when the probe cannot read processes.</summary>
public class InUseAdjusterTests
{
    private sealed class FakeProbe : IInUseProbe
    {
        private readonly bool _readable;
        private readonly Dictionary<string, ProcessHold> _holders;
        public IReadOnlyList<string>? LastPaths;

        public FakeProbe(bool readable, Dictionary<string, ProcessHold>? holders = null)
        {
            _readable = readable;
            _holders = holders ?? new Dictionary<string, ProcessHold>(StringComparer.Ordinal);
        }

        public InUseSnapshot Probe(IReadOnlyList<string> paths, CancellationToken ct)
        {
            LastPaths = paths;
            return _readable ? InUseSnapshot.FromHolders(_holders) : InUseSnapshot.Unreadable;
        }
    }

    private static ScanContext Ctx(DateTimeOffset now)
    {
        var env = WindowsEnvironment.FromProfile(@"C:\Users\test", @"C:\Users\test\AppData\Local\Temp");
        return new ScanContext(env, new ProtectedPaths(env), now);
    }

    private static ScanItem Item(string path, RiskTier tier, DateTimeOffset? modified = null,
                                 CleanupMethod? cleanup = null)
        => ScanItem.Create(path, Path.GetFileName(path), ToolId.Git, ItemCategory.BuildArtifact,
            100, 100, 1, modified, tier, "x", "rule." + Path.GetFileName(path), cleanup: cleanup ?? CleanupMethod.Trash);

    [Fact]
    public async Task Held_item_becomes_keep_with_process_name_and_pid()
    {
        var now = DateTimeOffset.Parse("2026-11-30T12:00:00Z");
        var item = Item(@"C:\Users\test\proj\node_modules", RiskTier.Safe);
        var probe = new FakeProbe(true, new(StringComparer.Ordinal)
        {
            [item.Path] = new ProcessHold(4242, "node.exe"),
        });

        var (items, warnings) = await new InUseAdjuster(probe).AdjustAsync(new[] { item }, Ctx(now), default);

        var outItem = Assert.Single(items);
        Assert.Equal(RiskTier.Keep, outItem.Tier);
        Assert.Contains(ItemFlag.InUse, outItem.Flags);
        Assert.Equal("node.exe", outItem.InUseBy);
        Assert.Equal(4242, outItem.InUsePid);
        Assert.Empty(warnings);
    }

    [Fact]
    public async Task Recently_modified_item_becomes_keep_without_a_process_name()
    {
        var now = DateTimeOffset.Parse("2026-11-30T12:00:00Z");
        var item = Item(@"C:\Users\test\proj\dist", RiskTier.Safe, modified: now.AddMinutes(-10));
        var probe = new FakeProbe(true);

        var (items, _) = await new InUseAdjuster(probe).AdjustAsync(new[] { item }, Ctx(now), default);

        var outItem = Assert.Single(items);
        Assert.Equal(RiskTier.Keep, outItem.Tier);
        Assert.Contains(ItemFlag.InUse, outItem.Flags);
        Assert.Null(outItem.InUseBy);
        Assert.Null(outItem.InUsePid);
    }

    [Fact]
    public async Task Untouched_item_older_than_an_hour_is_unchanged()
    {
        var now = DateTimeOffset.Parse("2026-11-30T12:00:00Z");
        var item = Item(@"C:\Users\test\proj\dist", RiskTier.Safe, modified: now.AddHours(-3));
        var (items, warnings) = await new InUseAdjuster(new FakeProbe(true)).AdjustAsync(new[] { item }, Ctx(now), default);

        var outItem = Assert.Single(items);
        Assert.Equal(RiskTier.Safe, outItem.Tier);
        Assert.DoesNotContain(ItemFlag.InUse, outItem.Flags);
        Assert.Empty(warnings);
    }

    [Fact]
    public async Task Unreadable_probe_warns_and_marks_nothing()
    {
        var now = DateTimeOffset.Parse("2026-11-30T12:00:00Z");
        var item = Item(@"C:\Users\test\proj\dist", RiskTier.Safe, modified: now.AddHours(-3));
        var (items, warnings) = await new InUseAdjuster(new FakeProbe(false)).AdjustAsync(new[] { item }, Ctx(now), default);

        var outItem = Assert.Single(items);
        Assert.Equal(RiskTier.Safe, outItem.Tier);
        Assert.DoesNotContain(ItemFlag.InUse, outItem.Flags);
        Assert.Single(warnings);
    }

    [Fact]
    public async Task Keep_and_virtual_items_are_not_probed()
    {
        var now = DateTimeOffset.Parse("2026-11-30T12:00:00Z");
        var keep = Item(@"C:\Users\test\proj\keepme", RiskTier.Keep, modified: now);
        var virtualItem = ScanItem.Create(VirtualItemPath.Make("docker", "image", "abc"), "img",
            ToolId.Docker, ItemCategory.Docker, 1, 1, 1, now, RiskTier.Review, "x", "docker.image",
            cleanup: CleanupMethod.None);
        var probe = new FakeProbe(true);

        var (items, _) = await new InUseAdjuster(probe).AdjustAsync(new[] { keep, virtualItem }, Ctx(now), default);

        Assert.Null(probe.LastPaths); // no candidates -> probe never called
        Assert.Equal(RiskTier.Keep, items[0].Tier);
        Assert.Equal(RiskTier.Review, items[1].Tier);           // virtual item left alone (not raised, not lowered)
        Assert.DoesNotContain(ItemFlag.InUse, items[1].Flags);
    }

    [Fact]
    public async Task Output_is_monotonic_toward_keep()
    {
        var now = DateTimeOffset.Parse("2026-11-30T12:00:00Z");
        var held = Item(@"C:\Users\test\a", RiskTier.Safe);
        var free = Item(@"C:\Users\test\b", RiskTier.Review, modified: now.AddHours(-5));
        var probe = new FakeProbe(true, new(StringComparer.Ordinal) { [held.Path] = new ProcessHold(1, "x.exe") });

        var before = new[] { held, free };
        var (after, _) = await new InUseAdjuster(probe).AdjustAsync(before, Ctx(now), default);

        Assert.True(AdjusterValidation.IsMonotonic(before, after));
    }

    [Fact]
    public async Task Adjusted_item_keeps_counted_bytes_and_localized_explanation()
    {
        var now = DateTimeOffset.Parse("2026-11-30T12:00:00Z");
        var item = ScanItem.Create(@"C:\Users\test\m\latest", "latest", ToolId.Ollama, ItemCategory.ModelWeights,
            100, 100, 1, now.AddMinutes(-5), RiskTier.Review, "en", "model.ollama", cleanup: CleanupMethod.None,
            countedBytes: 40, localizedExplanation: new Dictionary<string, string> { ["vi"] = "vi text" });

        var (items, _) = await new InUseAdjuster(new FakeProbe(true)).AdjustAsync(new[] { item }, Ctx(now), default);

        var outItem = Assert.Single(items);
        Assert.Equal(RiskTier.Keep, outItem.Tier);   // modified within the hour
        Assert.Equal(40, outItem.CountedBytes);
        Assert.Equal("vi text", outItem.LocalizedExplanation["vi"]);
    }
}
