using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels;

public enum SidebarGroupKind
{
    All,
    Tool,
    Category,
}

/// <summary>
/// One entry in the sidebar: either "All items", one tool, or one category. Carries the counts/size shown
/// beside it and the predicate used to filter the item list. Read-only view data.
/// </summary>
public sealed class SidebarGroup
{
    private readonly ToolId? _tool;
    private readonly ItemCategory? _category;

    private SidebarGroup(SidebarGroupKind kind, string title, int count, long bytes, ToolId? tool, ItemCategory? category)
    {
        Kind = kind;
        Title = title;
        Count = count;
        Bytes = bytes;
        _tool = tool;
        _category = category;
    }

    public SidebarGroupKind Kind { get; }
    public string Title { get; }
    public int Count { get; }
    public long Bytes { get; }

    /// <summary>Count as a string, so the XAML binds a string directly (no implicit conversion).</summary>
    public string CountText => Count.ToString(System.Globalization.CultureInfo.InvariantCulture);

    /// <summary>Stable identity for selection across rebuilds (survives a language switch or a rescan).</summary>
    public string Key => Kind switch
    {
        SidebarGroupKind.All => "all",
        SidebarGroupKind.Tool => $"tool:{_tool!.Value.RawValue}",
        SidebarGroupKind.Category => $"category:{_category}",
        _ => "all",
    };

    public static SidebarGroup All(string title, int count, long bytes)
        => new(SidebarGroupKind.All, title, count, bytes, null, null);

    public static SidebarGroup ForTool(ToolId tool, string title, int count, long bytes)
        => new(SidebarGroupKind.Tool, title, count, bytes, tool, null);

    public static SidebarGroup ForCategory(ItemCategory category, string title, int count, long bytes)
        => new(SidebarGroupKind.Category, title, count, bytes, null, category);

    public bool Matches(ScanItem item) => Kind switch
    {
        SidebarGroupKind.All => true,
        SidebarGroupKind.Tool => item.Tool == _tool!.Value,
        SidebarGroupKind.Category => item.Category == _category!.Value,
        _ => true,
    };
}
