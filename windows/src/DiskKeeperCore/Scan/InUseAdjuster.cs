using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Moves items toward <see cref="RiskTier.Keep"/> when a process of the user holds them or when they changed
/// in the last hour. One probe per scan over the candidate paths. Never raises a tier; see
/// <see cref="IItemAdjuster"/>. Port of the macOS <c>InUseAdjuster</c>, over the Windows Restart Manager
/// probe instead of libproc.
/// </summary>
public sealed class InUseAdjuster : IItemAdjuster
{
    public string Name => "in-use";
    public static readonly TimeSpan RecentWindow = TimeSpan.FromHours(1);

    private readonly IInUseProbe _probe;

    public InUseAdjuster(IInUseProbe probe) => _probe = probe;

    public Task<AdjustResult> AdjustAsync(IReadOnlyList<ScanItem> items, ScanContext context, CancellationToken ct)
    {
        var candidates = items.Where(IsCandidate).ToList();
        if (candidates.Count == 0)
            return Task.FromResult(new AdjustResult(items, Array.Empty<ScanWarning>()));

        var snapshot = _probe.Probe(candidates.Select(i => i.Path).ToList(), ct);

        var warnings = new List<ScanWarning>();
        if (!snapshot.Readable)
            warnings.Add(new ScanWarning(ScanWarning.Kind.Other,
                "Couldn't check which apps are using files. Items were not marked in use."));

        var outItems = new List<ScanItem>(items.Count);
        foreach (var item in items)
        {
            if (!IsCandidate(item)) { outItems.Add(item); continue; }

            if (snapshot.Readable && snapshot.Holders.TryGetValue(item.Path, out var holder))
                outItems.Add(WithKeep(item, holder.Name, holder.Pid));
            else if (ModifiedRecently(item, context.Now))
                outItems.Add(WithKeep(item, null, null));        // "modified in the last hour"; no process name
            else
                outItems.Add(item);
        }

        return Task.FromResult(new AdjustResult(outItems, warnings));
    }

    /// <summary>Within the last hour, or a future mtime (clock skew / a tool writing now): treat as recent.</summary>
    private static bool ModifiedRecently(ScanItem item, DateTimeOffset now)
        => item.LastModified is DateTimeOffset m && (now - m) < RecentWindow;

    /// <summary>Virtual items are guarded by their tool; Keep items stay as they are.</summary>
    private static bool IsCandidate(ScanItem item)
        => item.Tier != RiskTier.Keep && !item.IsVirtual;

    private static ScanItem WithKeep(ScanItem item, string? inUseBy, int? inUsePid)
    {
        var flags = new HashSet<ItemFlag>(item.Flags) { ItemFlag.InUse };
        return ScanItem.Create(
            path: item.Path,
            displayName: item.DisplayName,
            tool: item.Tool,
            category: item.Category,
            sizeAllocated: item.SizeAllocated,
            sizeLogical: item.SizeLogical,
            fileCount: item.FileCount,
            lastModified: item.LastModified,
            tier: RiskTier.Keep,
            explanation: item.Explanation,
            ruleId: item.RuleId,
            project: item.Project,
            cleanup: item.Cleanup,
            requiresAppQuit: item.RequiresAppQuit,
            flags: flags,
            groupId: item.GroupId,
            inUseBy: inUseBy,
            inUsePid: inUsePid,
            reclaimableBytes: item.ReclaimableBytes,
            reclaimIsEstimate: item.ReclaimIsEstimate,
            id: item.Id,
            countedBytes: item.CountedBytes,
            localizedExplanation: item.LocalizedExplanation,
            localizedTitle: item.LocalizedTitle);
    }
}
