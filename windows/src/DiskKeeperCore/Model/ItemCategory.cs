namespace DiskKeeperCore.Model;

/// <summary>
/// Broad kind of a scan item. JSON values equal the Swift case names (camelCase converter):
/// <c>aiToolData</c>, <c>worktree</c>, ... Port of the Swift <c>ItemCategory</c>.
/// </summary>
public enum ItemCategory
{
    AiToolData,
    Worktree,
    BuildArtifact,
    ModelWeights,
    SystemJunk,
    Docker,
    // M4 (append only; order is the raw-value list tests pin)
    LargeFile,
    Duplicate,
    Application,
    AppLeftover,
    StartupItem,
}

public static class ItemCategoryExtensions
{
    /// <summary>Categories a JSON rule may use. The M4 categories are produced by built-in scanners only.</summary>
    public static readonly IReadOnlySet<ItemCategory> RuleCategories = new HashSet<ItemCategory>
    {
        ItemCategory.AiToolData, ItemCategory.Worktree, ItemCategory.BuildArtifact,
        ItemCategory.ModelWeights, ItemCategory.SystemJunk, ItemCategory.Docker,
    };

    public static bool IsRuleCategory(this ItemCategory category) => RuleCategories.Contains(category);

    /// <summary>Personal data / per-item decisions: never bulk-selectable.</summary>
    public static bool IsNeverBulkSelectable(this ItemCategory category) => category switch
    {
        ItemCategory.ModelWeights or ItemCategory.LargeFile or ItemCategory.Duplicate
            or ItemCategory.Application or ItemCategory.AppLeftover or ItemCategory.StartupItem => true,
        _ => false,
    };

    /// <summary>English display name.</summary>
    public static string DisplayName(this ItemCategory category) => category switch
    {
        ItemCategory.AiToolData => "AI tool data",
        ItemCategory.Worktree => "Worktrees",
        ItemCategory.BuildArtifact => "Build artifacts",
        ItemCategory.ModelWeights => "Model weights",
        ItemCategory.SystemJunk => "Temporary files",
        ItemCategory.Docker => "Docker",
        ItemCategory.LargeFile => "Large files",
        ItemCategory.Duplicate => "Duplicates",
        ItemCategory.Application => "Applications",
        ItemCategory.AppLeftover => "App leftovers",
        ItemCategory.StartupItem => "Startup items",
        _ => category.ToString(),
    };
}
