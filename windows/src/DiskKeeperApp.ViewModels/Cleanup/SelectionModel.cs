using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels.Cleanup;

/// <summary>What the user has ticked for cleanup, keyed by <see cref="ScanItem.Id"/>.</summary>
/// <remarks>
/// Port of the macOS <c>SelectionModel</c>. There is deliberately <b>no bulk API for Review or Keep items</b>:
/// <see cref="SelectAllSafe"/> adds only <see cref="ScanItem.IsBulkSelectable"/> items, and a Keep item is
/// never selectable at all. This mirrors the engine's <see cref="SelectionMode"/> contract (task requirement
/// 1 / PLAN invariant 2); the engine re-checks it, this just keeps the UI from offering a bulk tick for
/// anything but Safe.
/// </remarks>
public sealed class SelectionModel
{
    private readonly HashSet<string> _selected = new(StringComparer.Ordinal);
    private readonly HashSet<string> _bulk = new(StringComparer.Ordinal);

    /// <summary>Raised whenever the set of selected ids changes (single toggle or bulk).</summary>
    public event Action? Changed;

    /// <summary>
    /// True when the current selection came from <see cref="SelectAllSafe"/> and has not been edited one item at
    /// a time since: the engine must then plan it in <see cref="SelectionMode.Bulk"/> so its bulk gate runs.
    /// </summary>
    public bool IsBulk => _selected.Count > 0 && _bulk.Count == _selected.Count;

    /// <summary>
    /// Ids that entered the selection through <see cref="SelectAllSafe"/> and are still selected. A mixed selection
    /// (hand ticks + Select all Safe) still plans exactly this subset in Bulk mode so the bulk gate runs (#235).
    /// </summary>
    public IReadOnlySet<string> BulkIds => _bulk;

    public int Count => _selected.Count;
    public bool IsEmpty => _selected.Count == 0;

    public bool IsSelected(string id) => _selected.Contains(id);

    /// <summary>Toggles an item. A non-selectable item (Keep / report-only) is ignored. Returns the new state.</summary>
    public bool Toggle(ScanItem item)
    {
        if (!item.IsSelectable) return false;
        bool now = !_selected.Contains(item.Id);
        SetSelected(item, now);
        return now;
    }

    /// <summary>Selects or deselects one item. A non-selectable item is ignored.</summary>
    public void SetSelected(ScanItem item, bool on)
    {
        if (!item.IsSelectable) return;
        bool changed = on ? _selected.Add(item.Id) : _selected.Remove(item.Id);
        if (!on) _bulk.Remove(item.Id);
        if (changed) Changed?.Invoke();
    }

    /// <summary>Adds ONLY Safe, bulk-selectable items ("Select all Safe"). Never Review, Keep or model weights.</summary>
    /// <returns>How many items ended up selected by this call.</returns>
    public int SelectAllSafe(IEnumerable<ScanItem> items)
    {
        bool changed = false;
        int added = 0;
        foreach (var item in items)
        {
            if (!item.IsBulkSelectable) continue;
            if (_selected.Add(item.Id)) { changed = true; added++; _bulk.Add(item.Id); }
        }
        if (changed) Changed?.Invoke();
        return added;
    }

    public void DeselectAll()
    {
        _bulk.Clear();
        if (_selected.Count == 0) return;
        _selected.Clear();
        Changed?.Invoke();
    }

    /// <summary>Resolves the selection against a current item list; ids no longer present or now non-selectable are dropped.</summary>
    public IReadOnlyList<ScanItem> SelectedItems(IEnumerable<ScanItem> items)
        => items.Where(i => i.IsSelectable && _selected.Contains(i.Id)).ToList();

    public SelectionSummary Summarize(IEnumerable<ScanItem> items)
    {
        var selected = SelectedItems(items);
        long bytes = selected.Sum(i => i.SizeAllocated);
        int review = selected.Count(i => i.Tier == RiskTier.Review);
        return new SelectionSummary(selected.Count, bytes, review);
    }
}

/// <summary>A snapshot of what is currently ticked.</summary>
public readonly record struct SelectionSummary(int Count, long Bytes, int ReviewCount);
