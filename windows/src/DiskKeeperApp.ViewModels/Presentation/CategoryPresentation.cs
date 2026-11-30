using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels.Presentation;

/// <summary>Maps an <see cref="ItemCategory"/> to its localization key.</summary>
public static class CategoryPresentation
{
    public static string Key(ItemCategory category) => category switch
    {
        ItemCategory.AiToolData => "category.aiToolData",
        ItemCategory.Worktree => "category.worktree",
        ItemCategory.BuildArtifact => "category.buildArtifact",
        ItemCategory.ModelWeights => "category.modelWeights",
        ItemCategory.SystemJunk => "category.systemJunk",
        ItemCategory.Docker => "category.docker",
        ItemCategory.LargeFile => "category.largeFile",
        ItemCategory.Duplicate => "category.duplicate",
        ItemCategory.Application => "category.application",
        ItemCategory.AppLeftover => "category.appLeftover",
        ItemCategory.StartupItem => "category.startupItem",
        _ => "category.systemJunk",
    };
}
