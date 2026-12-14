using DiskKeeperApp.ViewModels.Cleanup;
using DiskKeeperCore.Model;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class SelectionModelTests
{
    private static ScanItem Item(string path, RiskTier tier, ItemCategory category = ItemCategory.BuildArtifact, long size = 1024)
        => ScanItem.Create(path, System.IO.Path.GetFileName(path), new ToolId("test"), category, size, size, 1,
            DateTimeOffset.UnixEpoch, tier, "why", "rule." + path.GetHashCode());

    [Fact]
    public void SelectAllSafe_picks_only_safe_items()
    {
        var safe = Item(@"C:\u\a", RiskTier.Safe);
        var review = Item(@"C:\u\b", RiskTier.Review);
        var keep = Item(@"C:\u\c", RiskTier.Keep);
        var model = new SelectionModel();

        int added = model.SelectAllSafe(new[] { safe, review, keep });

        Assert.Equal(1, added);
        Assert.True(model.IsSelected(safe.Id));
        Assert.False(model.IsSelected(review.Id));
        Assert.False(model.IsSelected(keep.Id));
    }

    [Fact]
    public void SelectAllSafe_never_picks_model_weights_even_if_safe()
    {
        var weights = Item(@"C:\u\m", RiskTier.Safe, ItemCategory.ModelWeights);
        var model = new SelectionModel();
        model.SelectAllSafe(new[] { weights });
        Assert.False(model.IsSelected(weights.Id));
    }

    [Fact]
    public void Review_can_be_ticked_individually_but_keep_cannot()
    {
        var review = Item(@"C:\u\b", RiskTier.Review);
        var keep = Item(@"C:\u\c", RiskTier.Keep);
        var model = new SelectionModel();

        Assert.True(model.Toggle(review));
        Assert.True(model.IsSelected(review.Id));

        Assert.False(model.Toggle(keep));          // ignored: Keep is never selectable
        Assert.False(model.IsSelected(keep.Id));
    }

    [Fact]
    public void Summary_counts_bytes_and_review_items()
    {
        var safe = Item(@"C:\u\a", RiskTier.Safe, size: 2048);
        var review = Item(@"C:\u\b", RiskTier.Review, size: 1024);
        var model = new SelectionModel();
        model.SetSelected(safe, true);
        model.SetSelected(review, true);

        var sum = model.Summarize(new[] { safe, review });
        Assert.Equal(2, sum.Count);
        Assert.Equal(3072, sum.Bytes);
        Assert.Equal(1, sum.ReviewCount);
    }

    [Fact]
    public void Changed_fires_on_select_and_clear()
    {
        var safe = Item(@"C:\u\a", RiskTier.Safe);
        var model = new SelectionModel();
        int fired = 0;
        model.Changed += () => fired++;

        model.SetSelected(safe, true);
        model.SetSelected(safe, true);   // no-op: already selected
        model.DeselectAll();

        Assert.Equal(2, fired);
    }

    [Fact]
    public void IsBulk_only_for_pure_select_all_safe()
    {
        var safe = Item(@"C:\u\a", RiskTier.Safe);
        var review = Item(@"C:\u\b", RiskTier.Review);
        var model = new SelectionModel();
        Assert.False(model.IsBulk);
        model.SelectAllSafe(new[] { safe, review });
        Assert.True(model.IsBulk);
        model.Toggle(review);          // a hand-ticked item makes it Individual
        Assert.False(model.IsBulk);
        model.DeselectAll();
        model.Toggle(review);
        model.SelectAllSafe(new[] { safe });
        Assert.False(model.IsBulk);    // mixed with an earlier tick stays Individual
    }

    [Fact]
    public void Mixed_selection_exposes_only_the_select_all_safe_subset_as_BulkIds()
    {
        var tick = Item(@"C:\u\tick", RiskTier.Review);
        var safe = Item(@"C:\u\safe", RiskTier.Safe);
        var model = new SelectionModel();
        model.Toggle(tick);
        model.SelectAllSafe(new[] { safe, tick });
        Assert.False(model.IsBulk);
        Assert.Equal(new[] { safe.Id }, model.BulkIds.ToArray());   // the hand tick stays Individual
        model.Toggle(safe);                                         // un-ticking drops it from the bulk subset
        Assert.Empty(model.BulkIds);
    }
}
