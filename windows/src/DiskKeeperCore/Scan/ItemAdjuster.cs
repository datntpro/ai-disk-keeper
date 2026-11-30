using DiskKeeperCore.Model;

namespace DiskKeeperCore.Scan;

/// <summary>What an adjuster produced: the (possibly adjusted) items and any warnings it raised.</summary>
public readonly record struct AdjustResult(
    IReadOnlyList<ScanItem> Items,
    IReadOnlyList<ScanWarning> Warnings);

/// <summary>
/// A post-scan pass that may only make an item <i>more</i> cautious. Runs once over the finished item list.
/// Contract (enforced by <see cref="AdjusterValidation"/>): same ids, paths, sizes, file counts, rule ids and
/// cleanup method; the tier may only move toward <see cref="RiskTier.Keep"/> (never down); no item added,
/// items may be dropped. A violation discards that adjuster's whole output. Port of the macOS
/// <c>ItemAdjuster</c>.
/// </summary>
public interface IItemAdjuster
{
    string Name { get; }

    Task<AdjustResult> AdjustAsync(IReadOnlyList<ScanItem> items, ScanContext context, CancellationToken ct);
}

public static class AdjusterValidation
{
    /// <summary>True when <paramref name="after"/> is a legal result of adjusting <paramref name="before"/>.</summary>
    public static bool IsMonotonic(IReadOnlyList<ScanItem> before, IReadOnlyList<ScanItem> after)
    {
        var old = new Dictionary<string, ScanItem>(StringComparer.Ordinal);
        foreach (var b in before)
            if (!old.ContainsKey(b.Id)) old[b.Id] = b; // first wins, matching the macOS uniquing

        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var n in after)
        {
            if (!old.TryGetValue(n.Id, out var o)) return false;   // added or unknown id
            if (!seen.Add(n.Id)) return false;                     // duplicated id
            if (!string.Equals(n.Path, o.Path, StringComparison.Ordinal)) return false;
            if (n.SizeAllocated != o.SizeAllocated || n.SizeLogical != o.SizeLogical) return false;
            if (n.FileCount != o.FileCount) return false;
            if (!n.Cleanup.Equals(o.Cleanup)) return false;
            if (!string.Equals(n.RuleId, o.RuleId, StringComparison.Ordinal)) return false;
            if (n.Tier.Rank() < o.Tier.Rank()) return false;       // never less cautious
        }
        return true;
    }
}
