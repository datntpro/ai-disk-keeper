using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels.Presentation;

/// <summary>The name shown for an item in every list (scan, preview, results): one place so they cannot drift apart.</summary>
public static class ItemNames
{
    public static string Display(ScanItem item, Strings s)
    {
        if (item.RuleId == CodexSessionName.RuleId && CodexSessionName.TryFormat(item.Path, s) is { } day) return day;
        if (s.Language == AppLanguage.Vietnamese
            && item.LocalizedTitle.TryGetValue("vi", out var vi) && !string.IsNullOrWhiteSpace(vi)) return vi;
        return string.IsNullOrEmpty(item.DisplayName) ? item.Path : item.DisplayName;
    }
}
