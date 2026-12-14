using DiskKeeperApp.ViewModels.Cleanup;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Mvvm;
using DiskKeeperApp.ViewModels.Presentation;
using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels;

/// <summary>
/// One row shown in the item list. The display fields are computed once from a <see cref="ScanItem"/> and the
/// current language (a language switch rebuilds rows rather than mutating them). Selection is the one mutable
/// piece: when a <see cref="SelectionModel"/> is supplied, <see cref="IsSelected"/> reads and writes through
/// it, so the tick survives a row rebuild. With no selection model (the read-only case) the row carries no
/// selection and <see cref="CanSelect"/> is still computed but toggling is a no-op.
/// </summary>
public sealed class ScanItemRow : ObservableObject
{
    private readonly SelectionModel? _selection;

    public ScanItemRow(ScanItem item, Strings s, SelectionModel? selection = null)
    {
        Item = item;
        _selection = selection;
        CanSelect = item.IsSelectable;
        IsBulkSelectable = item.IsBulkSelectable;
        Name = (item.RuleId == CodexSessionName.RuleId ? CodexSessionName.TryFormat(item.Path, s) : null)
            ?? (string.IsNullOrEmpty(item.DisplayName) ? item.Path : item.DisplayName);
        Path = item.Path;
        ToolDisplay = item.Tool.KnownDisplayName ?? item.Tool.RawValue;
        Category = item.Category;
        CategoryDisplay = s[CategoryPresentation.Key(item.Category)];
        Tier = item.Tier;
        TierLabel = TierPresentation.Label(item.Tier, s);
        TierColorHex = TierPresentation.ColorHex(item.Tier);
        TierGlyph = TierPresentation.Glyph(item.Tier);
        SizeHuman = Bytes.Human(item.SizeAllocated);
        Explanation = PickExplanation(item, s);
        Flags = BuildFlags(item, s);
        FlagsText = string.Join(" · ", Flags);
        HasFlags = Flags.Count > 0;
        LockedReason = CanSelect
            ? string.Empty
            : s[item.Tier.IsSelectable() ? "a11y.locked.reportOnly" : "a11y.locked.keep"];
        LockedTooltip = CanSelect ? null : LockedReason;
        var rowName = s.Format("a11y.row", Name, TierLabel, SizeHuman);
        AccessibleName = CanSelect ? rowName : $"{rowName}. {LockedReason}";
        SelectAccessibleName = s.Format("a11y.select", Name, TierLabel, SizeHuman);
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

    /// <summary>True when the item may be cleaned at all (not a Keep / report-only item).</summary>
    public bool CanSelect { get; }
    /// <summary>Why the checkbox is disabled (shown as a tooltip and read by screen readers); empty when selectable.</summary>
    public string LockedReason { get; }
    /// <summary>Tooltip for the locked checkbox's wrapper; null (no tooltip at all) when the row is selectable.</summary>
    public string? LockedTooltip { get; }
    /// <summary>Screen-reader name for the row: name, tier, size.</summary>
    public string AccessibleName { get; }
    /// <summary>Screen-reader name for the selection checkbox.</summary>
    public string SelectAccessibleName { get; }

    /// <summary>True when the item may be included by "Select all Safe" (Safe tier only).</summary>
    public bool IsBulkSelectable { get; }

    /// <summary>Whether this item is ticked for cleanup. Routes through the shared <see cref="SelectionModel"/>.</summary>
    public bool IsSelected
    {
        get => _selection?.IsSelected(Item.Id) ?? false;
        set
        {
            if (_selection is null || !CanSelect) return;
            if (_selection.IsSelected(Item.Id) == value) return;
            _selection.SetSelected(Item, value);
            OnPropertyChanged();
        }
    }

    /// <summary>The list item container is named from <c>ToString()</c> by UI Automation, so return the accessible name.</summary>
    public override string ToString() => AccessibleName;

    /// <summary>Raises a change on <see cref="IsSelected"/> after the selection was changed in bulk elsewhere.</summary>
    public void NotifySelectionChanged() => OnPropertyChanged(nameof(IsSelected));

    /// <summary>The rule's text in the UI language (e.g. "vi"), falling back to the English text, then the tier blurb.</summary>
    private static string PickExplanation(ScanItem item, Strings s)
    {
        if (s.Language == AppLanguage.Vietnamese
            && item.LocalizedExplanation.TryGetValue("vi", out var vi) && !string.IsNullOrWhiteSpace(vi))
            return vi;
        return string.IsNullOrWhiteSpace(item.Explanation)
            ? TierPresentation.ShortExplanation(item.Tier, s)
            : item.Explanation;
    }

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
