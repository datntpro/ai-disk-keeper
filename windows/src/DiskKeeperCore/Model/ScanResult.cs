using System.Text.Json.Serialization;

namespace DiskKeeperCore.Model;

/// <summary>Aggregate of item counts and sizes. Port of the Swift <c>UsageTotals</c>.</summary>
public struct UsageTotals : IEquatable<UsageTotals>
{
    public int ItemCount { get; set; }
    public long AllocatedBytes { get; set; }
    public long LogicalBytes { get; set; }
    public int FileCount { get; set; }

    public static readonly UsageTotals Zero = new();

    public void Add(ScanItem item)
    {
        ItemCount += 1;
        AllocatedBytes += item.SizeAllocated;
        LogicalBytes += item.SizeLogical;
        FileCount += item.FileCount;
    }

    public static UsageTotals operator +(UsageTotals l, UsageTotals r) => new()
    {
        ItemCount = l.ItemCount + r.ItemCount,
        AllocatedBytes = l.AllocatedBytes + r.AllocatedBytes,
        LogicalBytes = l.LogicalBytes + r.LogicalBytes,
        FileCount = l.FileCount + r.FileCount,
    };

    public bool Equals(UsageTotals other) =>
        ItemCount == other.ItemCount && AllocatedBytes == other.AllocatedBytes &&
        LogicalBytes == other.LogicalBytes && FileCount == other.FileCount;

    public override bool Equals(object? obj) => obj is UsageTotals o && Equals(o);
    public override int GetHashCode() => HashCode.Combine(ItemCount, AllocatedBytes, LogicalBytes, FileCount);
}

/// <summary>
/// Result of one scan. Port of the Swift <c>ScanResult</c>.
/// Invariant: the sum over any single grouping (tier, category, tool, or project plus
/// <see cref="UnattributedTotals"/>) equals <see cref="Total"/>. The engine must emit non-overlapping items.
/// shortcut: the H6 <c>reclaimableEstimate</c> is not ported in v1 (foundation); add it with the Windows
/// reclaimable-space work (hardlink/ReFS clone detection).
/// </summary>
public sealed class ScanResult
{
    public const int CurrentSchemaVersion = 1;

    [JsonPropertyName("schemaVersion")] public int SchemaVersion { get; set; } = CurrentSchemaVersion;
    /// <summary>Engine order preserved, de-duplicated by id (first occurrence wins).</summary>
    [JsonPropertyName("items")] public IReadOnlyList<ScanItem> Items { get; set; } = Array.Empty<ScanItem>();
    [JsonPropertyName("warnings")] public IReadOnlyList<ScanWarning> Warnings { get; set; } = Array.Empty<ScanWarning>();
    [JsonPropertyName("startedAt")] public DateTimeOffset StartedAt { get; set; }
    [JsonPropertyName("finishedAt")] public DateTimeOffset? FinishedAt { get; set; }
    [JsonPropertyName("wasCancelled")] public bool WasCancelled { get; set; }

    /// <summary>Public constructor used by the engine; de-duplicates items by id.</summary>
    public static ScanResult Create(
        IEnumerable<ScanItem> items,
        DateTimeOffset startedAt,
        IEnumerable<ScanWarning>? warnings = null,
        DateTimeOffset? finishedAt = null,
        bool wasCancelled = false)
        => new()
        {
            SchemaVersion = CurrentSchemaVersion,
            Items = Deduplicated(items),
            Warnings = (warnings ?? Enumerable.Empty<ScanWarning>()).ToList(),
            StartedAt = startedAt,
            FinishedAt = finishedAt,
            WasCancelled = wasCancelled,
        };

    private static IReadOnlyList<ScanItem> Deduplicated(IEnumerable<ScanItem> items)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var result = new List<ScanItem>();
        foreach (var item in items)
            if (seen.Add(item.Id)) result.Add(item);
        return result;
    }

    private UsageTotals Sum(Func<ScanItem, bool> include)
    {
        var t = UsageTotals.Zero;
        foreach (var item in Items) if (include(item)) t.Add(item);
        return t;
    }

    [JsonIgnore] public UsageTotals Total => Sum(_ => true);

    /// <summary>Always has all three tiers.</summary>
    [JsonIgnore]
    public Dictionary<RiskTier, UsageTotals> TotalsByTier
    {
        get
        {
            var outMap = new Dictionary<RiskTier, UsageTotals>();
            foreach (RiskTier tier in Enum.GetValues<RiskTier>()) outMap[tier] = UsageTotals.Zero;
            foreach (var item in Items)
            {
                var t = outMap[item.Tier];
                t.Add(item);
                outMap[item.Tier] = t;
            }
            return outMap;
        }
    }

    [JsonIgnore]
    public Dictionary<ItemCategory, UsageTotals> TotalsByCategory
    {
        get
        {
            var m = new Dictionary<ItemCategory, UsageTotals>();
            foreach (var item in Items)
            {
                var t = m.GetValueOrDefault(item.Category);
                t.Add(item);
                m[item.Category] = t;
            }
            return m;
        }
    }

    [JsonIgnore]
    public Dictionary<ToolId, UsageTotals> TotalsByTool
    {
        get
        {
            var m = new Dictionary<ToolId, UsageTotals>();
            foreach (var item in Items)
            {
                var t = m.GetValueOrDefault(item.Tool);
                t.Add(item);
                m[item.Tool] = t;
            }
            return m;
        }
    }

    /// <summary>Items grouped by project; items with no project are excluded (see <see cref="UnattributedTotals"/>).</summary>
    [JsonIgnore]
    public Dictionary<ProjectRef, UsageTotals> TotalsByProject
    {
        get
        {
            var m = new Dictionary<ProjectRef, UsageTotals>();
            foreach (var item in Items)
            {
                if (item.Project is null) continue;
                var t = m.GetValueOrDefault(item.Project);
                t.Add(item);
                m[item.Project] = t;
            }
            return m;
        }
    }

    [JsonIgnore] public UsageTotals UnattributedTotals => Sum(i => i.Project is null);
    [JsonIgnore] public UsageTotals Reclaimable => Sum(i => i.IsSelectable);
    [JsonIgnore] public UsageTotals BulkReclaimable => Sum(i => i.IsBulkSelectable);

    /// <summary>Largest first by <see cref="ScanItem.SizeAllocated"/>; ties broken by id ascending. limit &lt;= 0 gives [].</summary>
    public IReadOnlyList<ScanItem> TopItems(int limit)
    {
        if (limit <= 0) return Array.Empty<ScanItem>();
        return Items
            .OrderByDescending(i => i.SizeAllocated)
            .ThenBy(i => i.Id, StringComparer.Ordinal)
            .Take(limit)
            .ToList();
    }
}
