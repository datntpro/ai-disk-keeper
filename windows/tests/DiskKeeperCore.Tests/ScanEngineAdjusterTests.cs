using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>The engine routes virtual items past the guard to their owning scanner and runs adjusters once
/// over the finished list, keeping only monotonic (toward-Keep) adjustments.</summary>
public class ScanEngineAdjusterTests
{
    private sealed class StubScanner : IScanner
    {
        private readonly IReadOnlyList<ScanItem> _items;
        public string Id { get; }
        public string? VirtualNamespace { get; }

        public StubScanner(string id, IReadOnlyList<ScanItem> items, string? ns = null)
        {
            Id = id;
            _items = items;
            VirtualNamespace = ns;
        }

        public async Task ScanAsync(ScanContext context, IScanSink sink, CancellationToken ct)
        {
            foreach (var item in _items) await sink.ItemAsync(item, ct);
        }
    }

    private sealed class MapAdjuster : IItemAdjuster
    {
        private readonly Func<ScanItem, ScanItem> _map;
        public string Name => "stub";
        public MapAdjuster(Func<ScanItem, ScanItem> map) => _map = map;

        public Task<AdjustResult> AdjustAsync(IReadOnlyList<ScanItem> items, ScanContext context, CancellationToken ct)
            => Task.FromResult(new AdjustResult(items.Select(_map).ToList(), Array.Empty<ScanWarning>()));
    }

    private static ScanContext Ctx()
    {
        var env = WindowsEnvironment.FromProfile(@"C:\Users\test", @"C:\Users\test\AppData\Local\Temp");
        return new ScanContext(env, new ProtectedPaths(env), DateTimeOffset.Parse("2026-11-30T12:00:00Z"));
    }

    private static ScanItem Real(string path, RiskTier tier)
        => ScanItem.Create(path, Path.GetFileName(path), ToolId.Git, ItemCategory.BuildArtifact,
            100, 100, 1, null, tier, "x", "rule." + Path.GetFileName(path));

    private static ScanItem Virtual(string kind, string id, RiskTier tier)
        => ScanItem.Create(VirtualItemPath.Make("docker", kind, id), id, ToolId.Docker, ItemCategory.Docker,
            100, 100, 1, null, tier, "x", "docker." + kind, cleanup: CleanupMethod.None);

    private static async Task<List<ScanEvent>> Run(ScanEngine engine)
    {
        var events = new List<ScanEvent>();
        await foreach (var ev in engine.ScanAsync()) events.Add(ev);
        return events;
    }

    [Fact]
    public async Task Virtual_item_passes_the_guard_only_from_its_owning_scanner()
    {
        var owner = new StubScanner("docker", new[] { Virtual("image", "a1", RiskTier.Review) }, ns: "docker");
        var impostor = new StubScanner("other", new[] { Virtual("image", "b2", RiskTier.Review) }, ns: null);
        var engine = new ScanEngine(Ctx(), new IScanner[] { owner, impostor });

        var result = ((ScanFinished)(await Run(engine)).Last(f => f is ScanFinished)).Result;

        var item = Assert.Single(result.Items);
        Assert.Equal("docker.image", item.RuleId);
        Assert.EndsWith("a1", item.Path);     // the impostor's b2 was dropped
    }

    [Fact]
    public async Task Adjuster_runs_once_and_its_result_reaches_the_terminal_result()
    {
        var items = new[] { Real(@"C:\Users\test\proj\build", RiskTier.Safe) };
        var adjuster = new MapAdjuster(i => i.Tier == RiskTier.Safe ? ToKeep(i) : i);
        var engine = new ScanEngine(Ctx(), new IScanner[] { new StubScanner("s", items) },
            adjusters: new IItemAdjuster[] { adjuster });

        var events = await Run(engine);

        Assert.Single(events, e => e is ScanItemsAdjusted);
        var result = ((ScanFinished)events.Last(e => e is ScanFinished)).Result;
        Assert.Equal(RiskTier.Keep, Assert.Single(result.Items).Tier);
    }

    [Fact]
    public async Task Non_monotonic_adjuster_output_is_rejected()
    {
        var items = new[] { Real(@"C:\Users\test\proj\build", RiskTier.Review) };
        // Tries to make the item LESS cautious (Review -> Safe): must be discarded.
        var adjuster = new MapAdjuster(i => Rebuild(i, RiskTier.Safe));
        var engine = new ScanEngine(Ctx(), new IScanner[] { new StubScanner("s", items) },
            adjusters: new IItemAdjuster[] { adjuster });

        var events = await Run(engine);

        Assert.DoesNotContain(events, e => e is ScanItemsAdjusted);
        var result = ((ScanFinished)events.Last(e => e is ScanFinished)).Result;
        Assert.Equal(RiskTier.Review, Assert.Single(result.Items).Tier);     // original kept
        Assert.Contains(result.Warnings, w => w.Message.Contains("rejected"));
    }

    private static ScanItem ToKeep(ScanItem i) => Rebuild(i, RiskTier.Keep);

    private static ScanItem Rebuild(ScanItem i, RiskTier tier)
        => ScanItem.Create(i.Path, i.DisplayName, i.Tool, i.Category, i.SizeAllocated, i.SizeLogical,
            i.FileCount, i.LastModified, tier, i.Explanation, i.RuleId, cleanup: i.Cleanup, id: i.Id);
}
