using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels.Presentation;

/// <summary>
/// The one source of truth for how a <see cref="RiskTier"/> is shown: label, colour and a glyph. Colour is
/// never the only signal (there is always a label and a distinct glyph), mirroring the macOS
/// <c>TierStyle</c>. Colours are hex strings so this stays free of any UI-toolkit type; the view turns them
/// into brushes.
/// </summary>
public static class TierPresentation
{
    /// <summary>Hex fill colour for the tier badge.</summary>
    public static string ColorHex(RiskTier tier) => tier switch
    {
        RiskTier.Safe => "#2E7D32",   // green
        RiskTier.Review => "#B26A00", // amber
        RiskTier.Keep => "#5F6368",   // grey
        _ => "#5F6368",
    };

    /// <summary>A distinct glyph per tier, so colour is not the only cue (filled circle / diamond / ring).</summary>
    public static string Glyph(RiskTier tier) => tier switch
    {
        RiskTier.Safe => "●",
        RiskTier.Review => "◆",
        RiskTier.Keep => "○",
        _ => "○",
    };

    public static string Label(RiskTier tier, Strings s) => s[LabelKey(tier)];
    public static string ShortExplanation(RiskTier tier, Strings s) => s[ShortKey(tier)];
    public static string LongExplanation(RiskTier tier, Strings s) => s[LongKey(tier)];

    private static string LabelKey(RiskTier tier) => $"tier.{Slug(tier)}.label";
    private static string ShortKey(RiskTier tier) => $"tier.{Slug(tier)}.short";
    private static string LongKey(RiskTier tier) => $"tier.{Slug(tier)}.long";

    private static string Slug(RiskTier tier) => tier switch
    {
        RiskTier.Safe => "safe",
        RiskTier.Review => "review",
        RiskTier.Keep => "keep",
        _ => "keep",
    };
}
