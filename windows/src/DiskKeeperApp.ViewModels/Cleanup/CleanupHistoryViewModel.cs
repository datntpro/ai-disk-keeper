using System.Collections.ObjectModel;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Mvvm;
using DiskKeeperCore.Cleanup;

namespace DiskKeeperApp.ViewModels.Cleanup;

/// <summary>
/// Reads the cleanup audit log (<c>audit.jsonl</c>) and shows it newest-first: one row per logged action,
/// with its time, path, result, size and detail (recycled location, skip reasons or error). Read-only; it
/// never writes. Logic-only and testable via an injected <see cref="ICleanupSource"/>.
/// </summary>
public sealed class CleanupHistoryViewModel : ObservableObject
{
    private readonly ICleanupSource _source;

    private Strings _s;
    private AppLanguage _language;
    private bool _loaded;
    private string _summaryText = string.Empty;

    public CleanupHistoryViewModel(ICleanupSource source, AppLanguage language = AppLanguage.English)
    {
        _source = source ?? throw new ArgumentNullException(nameof(source));
        _language = language;
        _s = Strings.For(language);
        RefreshCommand = new RelayCommand(Refresh);
    }

    public ObservableCollection<CleanupHistoryRow> Rows { get; } = new();
    public RelayCommand RefreshCommand { get; }

    public string Title => _s["history.title"];
    public string EmptyText => _s["history.empty"];
    public string RefreshButtonText => _s["history.refresh"];
    public bool IsEmpty => Rows.Count == 0;
    public string SummaryText { get => _summaryText; private set => SetProperty(ref _summaryText, value); }

    /// <summary>Reads the log once on first use; call <see cref="Refresh"/> to re-read.</summary>
    public void EnsureLoaded()
    {
        if (_loaded) return;
        Refresh();
    }

    public void Refresh()
    {
        _loaded = true;
        IReadOnlyList<AuditRecord> records;
        try { records = _source.ReadHistory(); }
        catch { records = Array.Empty<AuditRecord>(); }

        Rows.Clear();
        foreach (var record in records) Rows.Add(new CleanupHistoryRow(record, _s));
        int trashed = records.Count(r => r.Result == "trashed");
        SummaryText = _s.Format("history.summary", records.Count, trashed);
        OnPropertyChanged(nameof(IsEmpty));
    }

    public void SetLanguage(AppLanguage language)
    {
        if (_language == language) return;
        _language = language;
        _s = Strings.For(language);
        if (_loaded) Refresh();
        OnPropertyChanged(string.Empty);
    }
}
