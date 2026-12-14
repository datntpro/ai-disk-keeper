using System.Collections.ObjectModel;
using DiskKeeperApp.ViewModels.Cleanup;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Mvvm;
using DiskKeeperApp.ViewModels.Presentation;
using DiskKeeperApp.ViewModels.Scan;
using DiskKeeperApp.ViewModels.Settings;
using DiskKeeperCore.Model;
using DiskKeeperCore.Scan;

namespace DiskKeeperApp.ViewModels;

/// <summary>
/// Drives the main screen: a Scan button, live progress, a cancel/stop, a sidebar that groups items by tool
/// and by category, and a list of items with their tier, size, flags and explanation. The scan itself is
/// read-only. On top of it this view-model hosts the <b>selection</b> (Safe items can be bulk-selected, Review
/// only individually, Keep never) and the <b>cleanup flow</b> and <b>history</b>, which it exposes through
/// <see cref="Cleanup"/> and <see cref="History"/> when a <see cref="ICleanupSource"/> is supplied. The one
/// way cleanup ever runs is <see cref="CleanCommand"/> → <see cref="CleanupFlowViewModel"/> (dry-run preview →
/// confirm). Everything runs through injected seams (<see cref="IScanSource"/>, <see cref="ICleanupSource"/>)
/// so the whole thing is testable without a filesystem or the Recycle Bin.
/// </summary>
public sealed class ScanViewModel : ObservableObject
{
    private readonly Func<IScanSource> _sourceFactory;
    private readonly Action<Action> _dispatch;

    private readonly List<ScanItem> _raw = new();
    private List<ScanWarning> _warnings = new();
    private CancellationTokenSource? _cts;

    private readonly SelectionModel _selection = new();
    private readonly CleanupFlowViewModel? _cleanup;
    private readonly CleanupHistoryViewModel? _history;
    private string _selectionSummary = string.Empty;
    private bool _showHistory;

    private readonly AppSettingsStore? _settings;
    private readonly Func<string, bool> _reveal;
    private bool _showFirstRun;
    private ScanItemRow? _selectedRow;
    private string _detailMessage = string.Empty;

    private Strings _s;
    private AppLanguage _language;
    private string? _selectedKey = "all";

    private bool _isScanning;
    private string _statusText = string.Empty;
    private string _progressText = string.Empty;
    private string _totalsSummary = string.Empty;

    public ScanViewModel(Func<IScanSource> sourceFactory, Action<Action>? dispatch = null,
        AppLanguage language = AppLanguage.English, ICleanupSource? cleanupSource = null,
        AppSettingsStore? settings = null, Func<string, bool>? reveal = null)
    {
        _settings = settings;
        _reveal = reveal ?? (p => ExplorerReveal.Reveal(p));
        _showFirstRun = settings is not null && !settings.Load().FirstRunCompleted;
        _sourceFactory = sourceFactory ?? throw new ArgumentNullException(nameof(sourceFactory));
        _dispatch = dispatch ?? (a => a());
        _language = language;
        _s = Strings.For(language);

        ScanCommand = new RelayCommand(() => _ = RunScanAsync(), () => !IsScanning && _cleanup is not { IsActive: true });
        StopCommand = new RelayCommand(Stop, () => IsScanning);
        ToggleLanguageCommand = new RelayCommand(ToggleLanguage);
        SelectAllSafeCommand = new RelayCommand(SelectAllSafe, () => CleanupAvailable && !IsScanning);
        DeselectAllCommand = new RelayCommand(() => _selection.DeselectAll(), () => CleanupAvailable && _selection.Count > 0);
        CleanCommand = new RelayCommand(StartCleanup, () => CanClean);
        ShowScanCommand = new RelayCommand(() => ShowHistory = false);
        ShowHistoryCommand = new RelayCommand(() => ShowHistory = true, () => CleanupAvailable);
        DismissFirstRunCommand = new RelayCommand(DismissFirstRun);
        StartFirstScanCommand = new RelayCommand(() => { DismissFirstRun(); if (!IsScanning) _ = RunScanAsync(); });
        OpenInExplorerCommand = new RelayCommand(OpenInExplorer, () => CanOpenInExplorer);

        if (cleanupSource is not null)
        {
            _cleanup = new CleanupFlowViewModel(cleanupSource, _dispatch, language);
            _history = new CleanupHistoryViewModel(cleanupSource, language);
            _cleanup.PropertyChanged += (_, _) =>
            {
                CleanCommand.RaiseCanExecuteChanged();
                ScanCommand.RaiseCanExecuteChanged();
                // A finished run changes the disk: refresh history so it is current when next shown.
                if (_cleanup.Stage == CleanupStage.Finished) _history?.Refresh();
            };
        }

        _selection.Changed += OnSelectionChanged;
        _statusText = _s["scan.idle"];
        UpdateSelectionSummary();
    }

    public ObservableCollection<SidebarGroup> Groups { get; } = new();
    public ObservableCollection<ScanItemRow> VisibleItems { get; } = new();

    public RelayCommand ScanCommand { get; }
    public RelayCommand StopCommand { get; }
    public RelayCommand ToggleLanguageCommand { get; }
    public RelayCommand SelectAllSafeCommand { get; }
    public RelayCommand DeselectAllCommand { get; }
    public RelayCommand CleanCommand { get; }
    public RelayCommand ShowScanCommand { get; }
    public RelayCommand ShowHistoryCommand { get; }
    public RelayCommand DismissFirstRunCommand { get; }
    public RelayCommand StartFirstScanCommand { get; }
    public RelayCommand OpenInExplorerCommand { get; }

    // --- first run + tier legend (#204) ---

    /// <summary>True until the user dismisses the first-run panel; remembered in the settings file.</summary>
    public bool ShowFirstRun
    {
        get => _showFirstRun;
        private set { if (SetProperty(ref _showFirstRun, value)) OnPropertyChanged(nameof(ShowScanContent)); }
    }

    /// <summary>The scan list and its controls: hidden (not just covered) while the first-run panel or History shows.</summary>
    public bool ShowScanContent => ShowScan && !_showFirstRun;

    public string FirstRunTitle => _s["firstRun.title"];
    public string FirstRunIntro => _s["firstRun.intro"];
    public string FirstRunScanPoint => _s["firstRun.point.scan"];
    public string FirstRunPreviewPoint => _s["firstRun.point.preview"];
    public string FirstRunTrashPoint => _s["firstRun.point.trash"];
    public string FirstRunKeepPoint => _s["firstRun.point.keep"];
    public string FirstRunTiersLabel => _s["firstRun.tiers"];
    public string FirstRunStartLabel => _s["firstRun.start"];
    public string FirstRunDismissLabel => _s["firstRun.dismiss"];
    public string LegendButtonLabel => _s["legend.button"];
    public string LegendTitle => _s["legend.title"];
    public IReadOnlyList<TierLegendEntry> LegendEntries => TierLegend.Build(_s);

    private void DismissFirstRun()
    {
        if (!ShowFirstRun) return;
        ShowFirstRun = false;
        var current = _settings?.Load();
        if (current is null) return;
        current.FirstRunCompleted = true;
        _settings!.Save(current);
    }

    // --- item detail pane + Open in Explorer (#203, #205) ---

    /// <summary>The row whose details are shown in the pane; null when nothing is selected.</summary>
    public ScanItemRow? SelectedRow
    {
        get => _selectedRow;
        set
        {
            if (!SetProperty(ref _selectedRow, value)) return;
            DetailMessage = string.Empty;
            OnPropertyChanged(nameof(HasSelectedRow));
            OnPropertyChanged(nameof(ShowDetailHint));
            OnPropertyChanged(nameof(CanOpenInExplorer));
            OnPropertyChanged(nameof(ExplorerUnavailableNote));
            OnPropertyChanged(nameof(HasExplorerUnavailableNote));
            OpenInExplorerCommand.RaiseCanExecuteChanged();
        }
    }

    public bool HasSelectedRow => _selectedRow is not null;
    public bool ShowDetailHint => _selectedRow is null;
    public bool CanOpenInExplorer => _selectedRow is not null && ExplorerReveal.CanReveal(_selectedRow.Path);
    public string ExplorerUnavailableNote => _selectedRow is not null && !CanOpenInExplorer ? _s["detail.virtual"] : string.Empty;
    public bool HasExplorerUnavailableNote => ExplorerUnavailableNote.Length > 0;
    public string DetailMessage { get => _detailMessage; private set { if (SetProperty(ref _detailMessage, value)) OnPropertyChanged(nameof(HasDetailMessage)); } }
    public bool HasDetailMessage => _detailMessage.Length > 0;

    public string DetailTitle => _s["detail.title"];
    public string DetailNoneText => _s["detail.none"];
    public string DetailPathLabel => _s["detail.path"];
    public string DetailSizeLabel => _s["detail.size"];
    public string DetailTierLabel => _s["detail.tier"];
    public string DetailToolLabel => _s["detail.tool"];
    public string DetailCategoryLabel => _s["detail.category"];
    public string DetailWhyLabel => _s["detail.why"];
    public string OpenInExplorerLabel => _s["detail.explorer"];

    private void OpenInExplorer()
    {
        if (_selectedRow is null || !CanOpenInExplorer) return;
        DetailMessage = _reveal(_selectedRow.Path) ? string.Empty : _s["detail.explorerFailed"];
    }

    /// <summary>The cleanup dry-run/confirm/results flow. Null when no cleanup source was supplied (read-only).</summary>
    public CleanupFlowViewModel? Cleanup => _cleanup;
    /// <summary>The audit-log history view. Null when no cleanup source was supplied.</summary>
    public CleanupHistoryViewModel? History => _history;
    public bool CleanupAvailable => _cleanup is not null;

    public bool ShowHistory
    {
        get => _showHistory;
        set
        {
            if (!SetProperty(ref _showHistory, value)) return;
            OnPropertyChanged(nameof(ShowScan));
            OnPropertyChanged(nameof(ShowScanContent));
            if (value) _history?.EnsureLoaded();
        }
    }
    public bool ShowScan => !_showHistory;

    public AppLanguage Language => _language;
    public Strings Strings => _s;

    // Localized labels bound directly by the view.
    public string Title => _s["app.title"];
    public string ScanButtonText => _isScanning ? _s["scan.scanning"] : _s["scan.start"];
    public string StopButtonText => _s["scan.stop"];
    public string ScanTooltip => _s["shortcut.scan"];
    public string StopTooltip => _s["shortcut.stop"];

    /// <summary>Raised with a short message a screen reader should announce (scan started / finished).</summary>
    public event Action<string>? Announced;
    public string ReadOnlyNote => _s["scan.readOnlyNote"];
    public string LanguageToggleLabel => _s["lang.toggle"];
    public string EmptyText => _raw.Count == 0 ? _s["list.empty"] : _s["list.emptyGroup"];
    public bool IsListEmpty => VisibleItems.Count == 0;

    // Selection / cleanup labels (bound by the view).
    public string SelectAllSafeLabel => _s["select.allSafe"];
    public string ClearSelectionLabel => _s["select.clear"];
    public string CleanButtonText => _s["cleanup.clean"];
    public string ScanTabLabel => _s["tab.scan"];
    public string HistoryTabLabel => _s["tab.history"];
    public string SelectionSummaryText { get => _selectionSummary; private set => SetProperty(ref _selectionSummary, value); }
    public int SelectionCount => _selection.Count;
    public bool HasSelection => _selection.Count > 0;

    /// <summary>Clean is possible only with a cleanup source, a non-empty selection, no scan in flight and no open flow.</summary>
    public bool CanClean => CleanupAvailable && _selection.Count > 0 && !IsScanning
        && _cleanup is { Stage: CleanupStage.Idle or CleanupStage.Finished or CleanupStage.Failed };

    private void SelectAllSafe()
    {
        _selection.SelectAllSafe(_raw);
    }

    private void StartCleanup()
    {
        if (_cleanup is null) return;
        var items = _selection.SelectedItems(_raw);
        if (items.Count == 0) return;
        _ = _cleanup.ReviewAsync(items,
            _selection.IsBulk ? DiskKeeperCore.Cleanup.SelectionMode.Bulk : DiskKeeperCore.Cleanup.SelectionMode.Individual,
            new HashSet<string>(_selection.BulkIds, StringComparer.Ordinal));
    }

    private void OnSelectionChanged()
    {
        UpdateSelectionSummary();
        // Reflect bulk selection changes on every visible row's checkbox.
        foreach (var row in VisibleItems) row.NotifySelectionChanged();
        DeselectAllCommand.RaiseCanExecuteChanged();
        CleanCommand.RaiseCanExecuteChanged();
    }

    private void UpdateSelectionSummary()
    {
        var sum = _selection.Summarize(_raw);
        SelectionSummaryText = sum.Count == 0
            ? _s["select.none"]
            : _s.Format("select.summary", sum.Count, Bytes.Human(sum.Bytes), sum.ReviewCount);
        OnPropertyChanged(nameof(SelectionCount));
        OnPropertyChanged(nameof(HasSelection));
    }

    public bool IsScanning
    {
        get => _isScanning;
        private set
        {
            if (!SetProperty(ref _isScanning, value)) return;
            OnPropertyChanged(nameof(ScanButtonText));
            ScanCommand.RaiseCanExecuteChanged();
            StopCommand.RaiseCanExecuteChanged();
            SelectAllSafeCommand.RaiseCanExecuteChanged();
            CleanCommand.RaiseCanExecuteChanged();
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
        // Starting a scan (button, Ctrl+R) means the panel has been seen; never scan behind it.
        DismissFirstRun();

        _cts = new CancellationTokenSource();
        IsScanning = true;
        _cleanup?.CancelPlanning(); // a plan for the previous result set must not outlive it
        ResetState();
        StatusText = _s["scan.scanning"];
        OnPropertyChanged(nameof(IsProgressVisible));
        Announced?.Invoke(_s["a11y.scanStarted"]);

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
        UpdateSelectionSummary();
        _cleanup?.SetLanguage(_language);
        _history?.SetLanguage(_language);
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
        // A fresh scan invalidates the old selection (ids point at the previous result set).
        _selection.DeselectAll();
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
            VisibleItems.Add(new ScanItemRow(item, _s, _selection));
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
        Announced?.Invoke(cancelled
            ? _s["scan.cancelled"]
            : _s.Format("a11y.scanFinished", TotalsSummary));
        OnPropertyChanged(nameof(WarningCount));
        OnPropertyChanged(nameof(HasWarnings));
        OnPropertyChanged(nameof(WarningText));
        OnPropertyChanged(nameof(IsListEmpty));
        OnPropertyChanged(nameof(EmptyText));
    }

    private void RefilterVisible()
    {
        // Rows are rebuilt, so keep the detail pane on the same item when it is still listed.
        var keepId = _selectedRow?.Item.Id;
        VisibleItems.Clear();
        var selected = SelectedGroup;
        foreach (var item in _raw)
            if (selected is null || selected.Matches(item))
                VisibleItems.Add(new ScanItemRow(item, _s, _selection));
        SelectedRow = keepId is null ? null : VisibleItems.FirstOrDefault(r => r.Item.Id == keepId);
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
            // Reclaimable = what can be ticked: Keep-tier and report-only items (e.g. model weights) are left out.
            if (item.IsSelectable) bytes += item.CountedSize;
            perTier[item.Tier]++;
        }
        TotalsSummary = _s.Format("totals.summary", _raw.Count, Bytes.Human(bytes),
            perTier[RiskTier.Safe], perTier[RiskTier.Review], perTier[RiskTier.Keep]);
        UpdateSelectionSummary();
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
            SidebarGroup.All(_s["sidebar.all"], _raw.Count, _raw.Sum(i => i.CountedSize)),
        };

        var byTool = _raw.GroupBy(i => i.Tool)
            .Select(g => (Tool: g.Key, Count: g.Count(), Bytes: g.Sum(i => i.CountedSize)))
            .OrderByDescending(x => x.Bytes).ThenBy(x => x.Tool.RawValue, StringComparer.Ordinal);
        foreach (var g in byTool)
            result.Add(SidebarGroup.ForTool(g.Tool, g.Tool.KnownDisplayName ?? g.Tool.RawValue, g.Count, g.Bytes));

        var byCategory = _raw.GroupBy(i => i.Category)
            .Select(g => (Category: g.Key, Count: g.Count(), Bytes: g.Sum(i => i.CountedSize)))
            .OrderByDescending(x => x.Bytes).ThenBy(x => (int)x.Category);
        foreach (var g in byCategory)
            result.Add(SidebarGroup.ForCategory(g.Category, _s[CategoryPresentation.Key(g.Category)], g.Count, g.Bytes));

        return result;
    }

    // An empty property name tells bindings every property may have changed (used on a language switch).
    private void RaiseAllChanged() => OnPropertyChanged(string.Empty);
}
