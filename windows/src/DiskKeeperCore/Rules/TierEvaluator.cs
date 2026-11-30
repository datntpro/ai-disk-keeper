using DiskKeeperCore.Model;

namespace DiskKeeperCore.Rules;

/// <summary>Facts about a candidate item that <c>tierWhen</c> conditions are evaluated against.</summary>
public readonly struct ItemFacts
{
    public DateTimeOffset? LastModified { get; init; }
    public long SizeAllocated { get; init; }
    /// <summary>Marker names (from the rule's <c>markerExists</c> conditions) found next to / inside the item.</summary>
    public IReadOnlySet<string> ExistingMarkers { get; init; }

    public ItemFacts(DateTimeOffset? lastModified = null, long sizeAllocated = 0, IReadOnlySet<string>? existingMarkers = null)
    {
        LastModified = lastModified;
        SizeAllocated = sizeAllocated;
        ExistingMarkers = existingMarkers ?? new HashSet<string>();
    }
}

/// <summary>Port of the macOS <c>TierEvaluator</c>.</summary>
public static class TierEvaluator
{
    /// <summary>
    /// Most-restrictive-wins: among the <c>tierWhen</c> entries whose condition holds, the most cautious
    /// tier wins (keep &gt; review &gt; safe); order never matters. With no match the rule's base
    /// <see cref="LoadedRule.Tier"/> applies. Protected paths outrank every tier and are enforced by the
    /// guard before evaluation.
    /// </summary>
    public static RiskTier Evaluate(LoadedRule rule, ItemFacts facts, DateTimeOffset now)
    {
        RiskTier? best = null;
        foreach (var when in rule.TierWhen)
        {
            if (!Holds(when.If, facts, now)) continue;
            best = best is null ? when.Tier : best.Value.EscalatedTo(when.Tier);
        }
        return best ?? rule.Tier;
    }

    internal static bool Holds(TierCondition c, ItemFacts facts, DateTimeOffset now)
    {
        if (c.OlderThanDays is not null || c.NewerThanDays is not null)
        {
            if (facts.LastModified is not { } modified) return false;
            double ageSeconds = Math.Max(0, (now - modified).TotalSeconds); // future mtime counts as age 0
            if (c.OlderThanDays is { } older && !(ageSeconds > older * 86_400)) return false;
            if (c.NewerThanDays is { } newer && !(ageSeconds < newer * 86_400)) return false;
        }
        if (c.SizeOverMB is { } mb && !(facts.SizeAllocated > mb * 1_000_000)) return false;
        if (c.MarkerExists is { } marker && !facts.ExistingMarkers.Contains(marker)) return false;
        return true;
    }
}
