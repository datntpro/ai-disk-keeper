using System.Collections.ObjectModel;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Mvvm;
using DiskKeeperApp.ViewModels.Presentation;
using DiskKeeperApp.ViewModels.Scan;
using DiskKeeperCore.Model;
using DiskKeeperCore.Scan;

namespace DiskKeeperApp.ViewModels;

/// <summary>
/// Drives the v4 read-only screen: a Scan button, live progress, a cancel/stop, a sidebar that groups items
/// by tool and by category, and a list of items with their tier, size, flags and explanation. It NEVER
/// cleans, deletes or moves anything; there is no selection and no cleanup command. The scan itself runs
/// through an injected <see cref="IScanSource"/> so this type is testable without a filesystem.
/// </summary>
public sealed class ScanViewModel : ObservableObject
{
    private readonly Func<IScanSource> _sourceFactory;
    private readonly Action<Action> _dispatch;

    private readonly List<ScanItem> _raw = new();
    private List<ScanWarning> _warnings = new();
    private CancellationTokenSource? _cts;

    private Strings _s;
    private AppLanguage _language;
    private string? _selectedKey = "all";

    private bool _isScanning;
    private string _statusText = string.Empty;
    private string _progressText = string.Empty;
    private string _totalsSummary = string.Empty;

    public ScanViewModel(Func<IScanSource> sourceFactory, Action<Action>? dispatch = null, AppLanguage language = AppLanguage.English)
    {
        _sourceFactory = sourceFactory ?? throw new ArgumentNullException(nameof(sourceFactory));
        _dispatch = dispatch ?? (a => a());
        _language = language;
        _s = Strings.For(language);

        ScanCommand = new RelayCommand(() => _ = RunScanAsync(), () => !IsScanning);
        StopCommand = new RelayCommand(Stop, () => IsScanning);
        ToggleLanguageCommand = new RelayCommand(ToggleLanguage);

        _statusText = _s["scan.idle"];
    }

    public ObservableCollection<SidebarGroup> Groups { get; } = new();
    public ObservableCollection<ScanItemRow> VisibleItems { get; } = new();

    public RelayCommand ScanCommand { get; }
    public RelayCommand StopCommand { get; }
    public RelayCommand ToggleLanguageCommand { get; }

    public AppLanguage Language => _language;
    public Strings Strings => _s;

    // Localized labels bound directly by the view.
    public string Title => _s["app.title"];
    public string ScanButtonText => _isScanning ? _s["scan.scanning"] : _s["scan.start"];
    public string StopButtonText => _s["scan.stop"];
    public string ReadOnlyNote => _s["scan.readOnlyNote"];
    public string LanguageToggleLabel => _s["lang.toggle"];
    public string EmptyText => _raw.Count == 0 ? _s["list.empty"] : _s["list.emptyGroup"];
    public bool IsListEmpty => VisibleItems.Count == 0;

    public bool IsScanning
    {
        get => _isScanning;
        private set
        {
            if (!SetProperty(ref _isScanning, value)) return;
            OnPropertyChanged(nameof(ScanButtonText));
            ScanCommand.RaiseCanExecuteChanged();
            StopCommand.RaiseCanExecuteChanged();
        }
    }

    public string StatusText { get => _statusText; private set => SetProperty(ref _statusText, value); }
    public string ProgressText { get => _progressText; private set => SetProperty(ref _progressText, value); }
    public bool IsProgressVisible => _isScanning;
    public string TotalsSummary { get => _totalsSummary; private set => SetProperty(ref _totalsSummary, value); }

    public int WarningCount => _warnings.Count;
    public bool HasWarnings => _warnings.Count > 0;
    public string WarningText => _s.Format("warnings.count", _warnings.Count);

    public SidebarGroup? SelectedGroup
    {
        get => Groups.FirstOrDefault(g => g.Key == _selectedKey) ?? Groups.FirstOrDefault();
        set
        {
            var newKey = value?.Key ?? "all";
            if (_selectedKey == newKey) return;
            _selectedKey = newKey;
            OnPropertyChanged();
            RefilterVisible();
        }
    }

    /// <summary>Runs one read-only scan to completion. Safe to await in tests.</summary>
    public async Task RunScanAsync()
    {
        if (IsScanning) return;

        _cts = new CancellationTokenSource();
        IsScanning = true;
        ResetState();
        StatusText = _s["scan.scanning"];
        OnPropertyChanged(nameof(IsProgressVisible));

        ScanResult? final = null;
        bool cancelled = false;
        try
        {
            var source = _sourceFactory();
            await foreach (var ev in source.ScanAsync(_cts.Token).ConfigureAwait(false))
            {
                switch (ev)
                {
                    case ScanItemFound f: _dispatch(() => OnItemFound(f.Item)); break;
                    case ScanProgressed p: _dispatch(() => OnProgress(p.Progress)); break;
                    case ScanItemsAdjusted a: _dispatch(() => OnItemsReplaced(a.Items)); break;
                    case ScanWarned w: _dispatch(() => OnWarning(w.Warning)); break;
                    case ScanFinished fin: final = fin.Result; break;
                    case ScanCancelled c: final = c.Result; cancelled = true; break;
                }
            }
        }
        catch (OperationCanceledException)
        {
            cancelled = true;
        }
        finally
        {
            var captured = final;
            var wasCancelled = cancelled;
            _dispatch(() => Finish(captured, wasCancelled));
            _cts?.Dispose();
            _cts = null;
        }
    }

    public void Stop() => _cts?.Cancel();

    private void ToggleLanguage()
    {
        _language = _language == AppLanguage.English ? AppLanguage.Vietnamese : AppLanguage.English;
        _s = Strings.For(_language);
        // Recompute the live status line in the new language.
        if (!_isScanning)
            StatusText = _raw.Count == 0 ? _s["scan.idle"] : (_statusIsCancelled ? _s["scan.cancelled"] : _s["scan.finished"]);
        else
            StatusText = _s["scan.scanning"];
        RebuildGroups();
        RefilterVisible();
        UpdateTotals();
        RaiseAllChanged();
    }

    private bool _statusIsCancelled;

    private void ResetState()
    {
        _raw.Clear();
        _warnings = new List<ScanWarning>();
        _statusIsCancelled = false;
        VisibleItems.Clear();
        Groups.Clear();
        ProgressText = string.Empty;
        UpdateTotals();
        RebuildGroups();
        OnPropertyChanged(nameof(WarningCount));
        OnPropertyChanged(nameof(HasWarnings));
        OnPropertyChanged(nameof(WarningText));
        OnPropertyChanged(nameof(IsListEmpty));
        OnPropertyChanged(nameof(EmptyText));
    }

    private void OnItemFound(ScanItem item)
    {
        _raw.Add(item);
        var selected = SelectedGroup;
        if (selected is null || selected.Matches(item))
            VisibleItems.Add(new ScanItemRow(item, _s));
        UpdateTotals();
        OnPropertyChanged(nameof(IsListEmpty));
        OnPropertyChanged(nameof(EmptyText));
    }

    private void OnProgress(ScanProgress p)
    {
        ProgressText = _s.Format("scan.progress", p.ScannersFinished, p.ScannersTotal, p.ItemsFound, Bytes.Human(p.BytesFound));
        RebuildGroups();
    }

    private void OnItemsReplaced(IReadOnlyList<ScanItem> items)
    {
        _raw.Clear();
        _raw.AddRange(items);
        RebuildGroups();
        RefilterVisible();
        UpdateTotals();
    }

    private void OnWarning(ScanWarning w)
    {
        _warnings.Add(w);
        OnPropertyChanged(nameof(WarningCount));
        OnPropertyChanged(nameof(HasWarnings));
        OnPropertyChanged(nameof(WarningText));
    }

    private void Finish(ScanResult? final, bool cancelled)
    {
        if (final is not null)
        {
            _raw.Clear();
            _raw.AddRange(final.Items);
            _warnings = final.Warnings.ToList();
            RebuildGroups();
            RefilterVisible();
            UpdateTotals();
        }

        _statusIsCancelled = cancelled;
        IsScanning = false;
        OnPropertyChanged(nameof(IsProgressVisible));
        ProgressText = string.Empty;
        StatusText = cancelled ? _s["scan.cancelled"] : _s["scan.finished"];
        OnPropertyChanged(nameof(WarningCount));
        OnPropertyChanged(nameof(HasWarnings));
        OnPropertyChanged(nameof(WarningText));
        OnPropertyChanged(nameof(IsListEmpty));
        OnPropertyChanged(nameof(EmptyText));
    }

    private void RefilterVisible()
    {
        VisibleItems.Clear();
        var selected = SelectedGroup;
        foreach (var item in _raw)
            if (selected is null || selected.Matches(item))
                VisibleItems.Add(new ScanItemRow(item, _s));
        OnPropertyChanged(nameof(IsListEmpty));
        OnPropertyChanged(nameof(EmptyText));
    }

    private void UpdateTotals()
    {
        long bytes = 0;
        var perTier = new Dictionary<RiskTier, int>();
        foreach (RiskTier t in Enum.GetValues<RiskTier>()) perTier[t] = 0;
        foreach (var item in _raw)
        {
            bytes += item.SizeAllocated;
            perTier[item.Tier]++;
        }
        TotalsSummary = _s.Format("totals.summary", _raw.Count, Bytes.Human(bytes),
            perTier[RiskTier.Safe], perTier[RiskTier.Review], perTier[RiskTier.Keep]);
    }

    private void RebuildGroups()
    {
        var desired = BuildGroups();
        Groups.Clear();
        foreach (var g in desired) Groups.Add(g);
        // Keep the selection stable; fall back to All if its group vanished.
        if (!Groups.Any(g => g.Key == _selectedKey))
            _selectedKey = "all";
        OnPropertyChanged(nameof(SelectedGroup));
    }

    private List<SidebarGroup> BuildGroups()
    {
        var result = new List<SidebarGroup>
        {
            SidebarGroup.All(_s["sidebar.all"], _raw.Count, _raw.Sum(i => i.SizeAllocated)),
        };

        var byTool = _raw.GroupBy(i => i.Tool)
            .Select(g => (Tool: g.Key, Count: g.Count(), Bytes: g.Sum(i => i.SizeAllocated)))
            .OrderByDescending(x => x.Bytes).ThenBy(x => x.Tool.RawValue, StringComparer.Ordinal);
        foreach (var g in byTool)
            result.Add(SidebarGroup.ForTool(g.Tool, g.Tool.KnownDisplayName ?? g.Tool.RawValue, g.Count, g.Bytes));

        var byCategory = _raw.GroupBy(i => i.Category)
            .Select(g => (Category: g.Key, Count: g.Count(), Bytes: g.Sum(i => i.SizeAllocated)))
            .OrderByDescending(x => x.Bytes).ThenBy(x => (int)x.Category);
        foreach (var g in byCategory)
            result.Add(SidebarGroup.ForCategory(g.Category, _s[CategoryPresentation.Key(g.Category)], g.Count, g.Bytes));

        return result;
    }

    // An empty property name tells bindings every property may have changed (used on a language switch).
    private void RaiseAllChanged() => OnPropertyChanged(string.Empty);
}
