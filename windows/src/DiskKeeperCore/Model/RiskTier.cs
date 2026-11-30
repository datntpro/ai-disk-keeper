namespace DiskKeeperCore.Model;

/// <summary>
/// How cautious the app is about an item. JSON values match the rule <c>"tier"</c> field
/// (<c>safe</c>, <c>review</c>, <c>keep</c>) via the camelCase enum converter.
/// Port of the Swift <c>RiskTier</c>.
/// </summary>
public enum RiskTier
{
    Safe,
    Review,
    Keep,
}

public static class RiskTierExtensions
{
    /// <summary>Ordered by caution: safe &lt; review &lt; keep.</summary>
    public static int Rank(this RiskTier tier) => tier switch
    {
        RiskTier.Safe => 0,
        RiskTier.Review => 1,
        RiskTier.Keep => 2,
        _ => 2,
    };

    /// <summary>Returns the more cautious of the two tiers. Callers may only <i>raise</i> a tier.</summary>
    public static RiskTier EscalatedTo(this RiskTier tier, RiskTier other) =>
        other.Rank() > tier.Rank() ? other : tier;

    /// <summary>Keep items are never selectable for cleanup.</summary>
    public static bool IsSelectable(this RiskTier tier) => tier != RiskTier.Keep;

    /// <summary>Only Safe items may be bulk-selected ("Select all Safe").</summary>
    public static bool IsBulkSelectable(this RiskTier tier) => tier == RiskTier.Safe;
}
