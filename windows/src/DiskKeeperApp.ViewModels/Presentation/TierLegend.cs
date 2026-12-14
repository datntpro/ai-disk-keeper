using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels.Presentation;

/// <summary>One line of the tier legend: the badge (glyph + label + colour) and what the tier means.</summary>
public sealed record TierLegendEntry(RiskTier Tier, string Glyph, string Label, string ColorHex, string ShortText, string LongText);

/// <summary>Builds the Safe / Review / Keep legend from the shared <see cref="TierPresentation"/> copy.</summary>
public static class TierLegend
{
    public static IReadOnlyList<TierLegendEntry> Build(Strings s)
        => new[] { RiskTier.Safe, RiskTier.Review, RiskTier.Keep }
            .Select(t => new TierLegendEntry(t, TierPresentation.Glyph(t), TierPresentation.Label(t, s),
                TierPresentation.ColorHex(t), TierPresentation.ShortExplanation(t, s), TierPresentation.LongExplanation(t, s)))
            .ToList();
}
