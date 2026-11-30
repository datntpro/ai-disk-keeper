using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Presentation;
using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels;

/// <summary>
/// One row shown in the item list. Pure display data computed from a <see cref="ScanItem"/> and the current
/// language; immutable, so a language switch rebuilds rows rather than mutating them. Read-only: it carries
/// no selection state and no cleanup action.
/// </summary>
public sealed class ScanItemRow
{
    public ScanItemRow(ScanItem item, Strings s)
    {
        Item = item;
        Name = string.IsNullOrEmpty(item.DisplayName) ? item.Path : item.DisplayName;
        Path = item.Path;
        ToolDisplay = item.Tool.KnownDisplayName ?? item.Tool.RawValue;
        Category = item.Category;
        CategoryDisplay = s[CategoryPresentation.Key(item.Category)];
        Tier = item.Tier;
        TierLabel = TierPresentation.Label(item.Tier, s);
        TierColorHex = TierPresentation.ColorHex(item.Tier);
        TierGlyph = TierPresentation.Glyph(item.Tier);
        SizeHuman = Bytes.Human(item.SizeAllocated);
        Explanation = string.IsNullOrWhiteSpace(item.Explanation)
            ? TierPresentation.ShortExplanation(item.Tier, s)
            : item.Explanation;
        Flags = BuildFlags(item, s);
        FlagsText = string.Join(" · ", Flags);
        HasFlags = Flags.Count > 0;
    }

    public ScanItem Item { get; }
    public string Name { get; }
    public string Path { get; }
    public string ToolDisplay { get; }
    public ItemCategory Category { get; }
    public string CategoryDisplay { get; }
    public RiskTier Tier { get; }
    public string TierLabel { get; }
    public string TierColorHex { get; }
    public string TierGlyph { get; }
    public string SizeHuman { get; }
    public string Explanation { get; }
    public IReadOnlyList<string> Flags { get; }
    public string FlagsText { get; }
    public bool HasFlags { get; }

    private static IReadOnlyList<string> BuildFlags(ScanItem item, Strings s)
    {
        var result = new List<string>();
        // Stable order independent of the HashSet enumeration order.
        foreach (var flag in Enum.GetValues<ItemFlag>())
        {
            if (!item.Flags.Contains(flag)) continue;
            var text = s[FlagKey(flag)];
            if (flag == ItemFlag.InUse && !string.IsNullOrEmpty(item.InUseBy))
                text = $"{text} ({item.InUseBy})";
            result.Add(text);
        }
        return result;
    }

    private static string FlagKey(ItemFlag flag) => flag switch
    {
        ItemFlag.SizeIncomplete => "flag.sizeIncomplete",
        ItemFlag.InUse => "flag.inUse",
        ItemFlag.Symlink => "flag.symlink",
        ItemFlag.OtherVolume => "flag.otherVolume",
        ItemFlag.NeedsFullDiskAccess => "flag.needsFullDiskAccess",
        ItemFlag.SharedStorage => "flag.sharedStorage",
        ItemFlag.Dataless => "flag.dataless",
        ItemFlag.ContainsProtectedContent => "flag.containsProtectedContent",
        ItemFlag.SuggestedKeeper => "flag.suggestedKeeper",
        _ => flag.ToString(),
    };
}
