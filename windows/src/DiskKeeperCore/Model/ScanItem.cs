using System.Text.Json.Serialization;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Model;

/// <summary>
/// One cleanable (or report-only) thing found by a scan. Pure data. Port of the Swift <c>ScanItem</c>.
/// Create instances with <see cref="Create"/> so the path is normalized and the id computed; the public
/// setters exist for JSON round-tripping.
/// </summary>
public sealed class ScanItem : IJsonOnDeserialized
{
    [JsonPropertyName("id")] public string Id { get; set; } = string.Empty;
    /// <summary>Lexically normalized absolute path (Windows form).</summary>
    [JsonPropertyName("path")] public string Path { get; set; } = string.Empty;
    [JsonPropertyName("displayName")] public string DisplayName { get; set; } = string.Empty;
    [JsonPropertyName("tool")] public ToolId Tool { get; set; }
    [JsonPropertyName("category")] public ItemCategory Category { get; set; }
    [JsonPropertyName("project")] public ProjectRef? Project { get; set; }
    /// <summary>Bytes on disk (what we show/sum).</summary>
    [JsonPropertyName("sizeAllocated")] public long SizeAllocated { get; set; }
    /// <summary>Apparent size.</summary>
    [JsonPropertyName("sizeLogical")] public long SizeLogical { get; set; }
    [JsonPropertyName("fileCount")] public int FileCount { get; set; }
    [JsonPropertyName("lastModified")] public DateTimeOffset? LastModified { get; set; }
    [JsonPropertyName("tier")] public RiskTier Tier { get; set; }
    [JsonPropertyName("explanation")] public string Explanation { get; set; } = string.Empty;
    [JsonPropertyName("ruleID")] public string RuleId { get; set; } = string.Empty;
    [JsonPropertyName("cleanup")] public CleanupMethod Cleanup { get; set; } = CleanupMethod.Trash;
    [JsonPropertyName("requiresAppQuit")] public string? RequiresAppQuit { get; set; }
    [JsonPropertyName("flags")] public HashSet<ItemFlag> Flags { get; set; } = new();
    [JsonPropertyName("groupID")] public string? GroupId { get; set; }
    /// <summary>Name of the process that keeps this item busy (set by the in-use adjuster with <see cref="ItemFlag.InUse"/>).</summary>
    [JsonPropertyName("inUseBy")] public string? InUseBy { get; set; }
    [JsonPropertyName("inUsePID")] public int? InUsePid { get; set; }
    /// <summary>Bytes that deleting this item would really free (null = unknown). Never above <see cref="SizeAllocated"/>. Information only.</summary>
    [JsonPropertyName("reclaimableBytes")] public long? ReclaimableBytes { get; set; }
    [JsonPropertyName("reclaimIsEstimate")] public bool ReclaimIsEstimate { get; set; }
    /// <summary>
    /// Bytes this item contributes to totals (null = <see cref="SizeAllocated"/>). Ollama blobs shared by several
    /// models are counted once, on the first model by name; the row keeps the full <see cref="SizeAllocated"/>.
    /// </summary>
    [JsonPropertyName("countedBytes")] public long? CountedBytes { get; set; }
    /// <summary>Rule explanation by language code ("vi"); empty when the rule has none. <see cref="Explanation"/> is English.</summary>
    [JsonPropertyName("localizedExplanation")] public Dictionary<string, string> LocalizedExplanation { get; set; } = new();

    /// <summary>Rule title by language code ("vi"), set only when <see cref="DisplayName"/> is the rule title; empty otherwise.</summary>
    [JsonPropertyName("localizedTitle")] public Dictionary<string, string> LocalizedTitle { get; set; } = new();

    /// <summary>The size to add into totals and sidebar sums.</summary>
    [JsonIgnore] public long CountedSize => Math.Max(0, Math.Min(CountedBytes ?? SizeAllocated, SizeAllocated));

    /// <summary>"&lt;ruleID&gt;|&lt;lexically normalized absolute path&gt;".</summary>
    public static string MakeId(string ruleId, string path) => $"{ruleId}|{WindowsPath.Lexical(path)}";

    public static ScanItem Create(
        string path,
        string displayName,
        ToolId tool,
        ItemCategory category,
        long sizeAllocated,
        long sizeLogical,
        int fileCount,
        DateTimeOffset? lastModified,
        RiskTier tier,
        string explanation,
        string ruleId,
        ProjectRef? project = null,
        CleanupMethod? cleanup = null,
        string? requiresAppQuit = null,
        IEnumerable<ItemFlag>? flags = null,
        string? groupId = null,
        string? inUseBy = null,
        int? inUsePid = null,
        long? reclaimableBytes = null,
        bool reclaimIsEstimate = false,
        string? id = null,
        long? countedBytes = null,
        IReadOnlyDictionary<string, string>? localizedExplanation = null,
        IReadOnlyDictionary<string, string>? localizedTitle = null)
    {
        if (!WindowsPath.IsAbsolute(path))
            throw new ArgumentException("ScanItem requires an absolute path", nameof(path));
        var normalized = WindowsPath.Lexical(path);
        var item = new ScanItem
        {
            Path = normalized,
            Id = id ?? MakeId(ruleId, normalized),
            DisplayName = displayName,
            Tool = tool,
            Category = category,
            Project = project,
            SizeAllocated = sizeAllocated,
            SizeLogical = sizeLogical,
            FileCount = fileCount,
            LastModified = lastModified,
            Tier = tier,
            Explanation = explanation,
            RuleId = ruleId,
            Cleanup = cleanup ?? CleanupMethod.Trash,
            RequiresAppQuit = requiresAppQuit,
            Flags = flags is null ? new HashSet<ItemFlag>() : new HashSet<ItemFlag>(flags),
            GroupId = groupId,
            InUseBy = inUseBy,
            InUsePid = inUsePid,
            ReclaimableBytes = ClampReclaim(reclaimableBytes, sizeAllocated),
            ReclaimIsEstimate = reclaimIsEstimate,
            CountedBytes = countedBytes,
            LocalizedExplanation = localizedExplanation is null
                ? new Dictionary<string, string>()
                : new Dictionary<string, string>(localizedExplanation),
            LocalizedTitle = localizedTitle is null
                ? new Dictionary<string, string>()
                : new Dictionary<string, string>(localizedTitle),
        };
        return item;
    }

    private static long? ClampReclaim(long? bytes, long allocated)
        => bytes is null ? null : Math.Max(0, Math.Min(bytes.Value, allocated));

    /// <summary>
    /// True when the path is a <see cref="VirtualItemPath"/> (no file behind it, e.g. a Docker image). Virtual
    /// items skip the filesystem guard and the in-use adjuster; their tool enforces its own safety.
    /// </summary>
    [JsonIgnore] public bool IsVirtual => VirtualItemPath.TryParse(Path, out _);

    /// <summary><c>Tier.IsSelectable() &amp;&amp; Cleanup.IsActionable</c>.</summary>
    [JsonIgnore] public bool IsSelectable => Tier.IsSelectable() && Cleanup.IsActionable;

    /// <summary>Selectable, Safe, and not in a never-bulk category.</summary>
    [JsonIgnore] public bool IsBulkSelectable => IsSelectable && Tier.IsBulkSelectable() && !Category.IsNeverBulkSelectable();

    public void OnDeserialized()
    {
        if (!WindowsPath.IsAbsolute(Path))
            throw new System.Text.Json.JsonException("Path must be absolute");
        if (SizeAllocated < 0 || SizeLogical < 0) throw new System.Text.Json.JsonException("Negative size");
        if (FileCount < 0) throw new System.Text.Json.JsonException("Negative file count");
        Path = WindowsPath.Lexical(Path);
        ReclaimableBytes = ClampReclaim(ReclaimableBytes, SizeAllocated);
        if (string.IsNullOrEmpty(Id)) Id = MakeId(RuleId, Path);
        Cleanup ??= CleanupMethod.Trash;
        Flags ??= new HashSet<ItemFlag>();
        LocalizedExplanation ??= new Dictionary<string, string>();
        LocalizedTitle ??= new Dictionary<string, string>();
    }
}
