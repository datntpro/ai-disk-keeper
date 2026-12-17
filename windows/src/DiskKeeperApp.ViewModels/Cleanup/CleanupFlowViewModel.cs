using System.Collections.ObjectModel;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Mvvm;
using DiskKeeperApp.ViewModels.Presentation;
using DiskKeeperCore.Cleanup;
using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels.Cleanup;

/// <summary>Where the cleanup flow is. Mirrors the macOS <c>CleanupFlowModel.State</c>.</summary>
public enum CleanupStage
{
    Idle,
    Planning,
    /// <summary>The ONLY stage from which <see cref="CleanupFlowViewModel.ConfirmCommand"/> acts.</summary>
    Previewing,
    Executing,
    Finished,
    Failed,
}

/// <summary>
/// The one path to <see cref="CleanupEngine.Execute"/>: review (dry run) → preview → confirm → results.
/// Nothing is ever deleted without a dry-run plan the user sees and confirms, and the UI never calls the
/// engine's execute without going through <see cref="ConfirmCommand"/>. Port of the macOS
/// <c>CleanupFlowModel</c>, trimmed to the Trash-only Windows v5b engine (no compress / duplicate actions).
/// Logic-only and testable: the engine is injected via <see cref="ICleanupSource"/> and UI-thread marshalling
/// via a dispatch delegate, so no WinUI type appears here.
/// </summary>
public sealed class CleanupFlowViewModel : ObservableObject
{
    private readonly ICleanupSource _source;
    private readonly Action<Action> _dispatch;

    private Strings _s;
    private AppLanguage _language;

    private CleanupStage _stage = CleanupStage.Idle;
    private IReadOnlyList<ScanItem> _items = Array.Empty<ScanItem>();
    private SelectionMode _mode = SelectionMode.Individual;
    private IReadOnlySet<string>? _bulkIds;
    private CleanupPlan? _plan;
    private CleanupReport? _report;
    private string _noticeText = string.Empty;
    private string _failureText = string.Empty;
    private string _progressText = string.Empty;
    private string _previewTotalsText = string.Empty;
    private string _resultSummaryText = string.Empty;
    private string _auditFailureText = string.Empty;

    // Bumped whenever a plan is requested or abandoned; a late Plan() result is dropped unless it still matches.
    private int _planGeneration;
    private CancellationTokenSource? _executeCts;
    private CancellationTokenSource? _planCts;

    public CleanupFlowViewModel(ICleanupSource source, Action<Action>? dispatch = null, AppLanguage language = AppLanguage.English)
    {
        _source = source ?? throw new ArgumentNullException(nameof(source));
        _dispatch = dispatch ?? (a => a());
        _language = language;
        _s = Strings.For(language);

        ConfirmCommand = new RelayCommand(() => _ = ConfirmAsync(), () => _stage == CleanupStage.Previewing && HasExecutable);
        CloseCommand = new RelayCommand(Dismiss, () => _stage != CleanupStage.Executing);
        StopCommand = new RelayCommand(Stop, () => _stage == CleanupStage.Executing);
        RecheckCommand = new RelayCommand(() => _ = RecheckAsync(), () => _stage == CleanupStage.Previewing);
    }

    public ObservableCollection<CleanupPlanRow> PreviewTrashRows { get; } = new();
    public ObservableCollection<CleanupPlanRow> PreviewBlockedRows { get; } = new();
    public ObservableCollection<CleanupResultRow> ResultRows { get; } = new();

    public RelayCommand ConfirmCommand { get; }
    public RelayCommand CloseCommand { get; }
    public RelayCommand StopCommand { get; }
    public RelayCommand RecheckCommand { get; }

    public CleanupStage Stage => _stage;
    public bool IsIdle => _stage == CleanupStage.Idle;
    public bool IsPlanning => _stage == CleanupStage.Planning;
    public bool IsPreviewing => _stage == CleanupStage.Previewing;
    public bool IsExecuting => _stage == CleanupStage.Executing;
    public bool IsFinished => _stage == CleanupStage.Finished;
    public bool IsFailed => _stage == CleanupStage.Failed;
    /// <summary>True whenever a sheet/overlay should be shown (any stage past Idle).</summary>
    public bool IsActive => _stage != CleanupStage.Idle;

    public int ExecutableCount => _plan?.ExecutableEntries.Count ?? 0;
    public int BlockedCount => _plan?.BlockedCount ?? 0;
    public bool HasExecutable => ExecutableCount > 0;
    public bool HasBlocked => BlockedCount > 0;

    public string PreviewTitle => _s["cleanup.preview.title"];
    public string PreviewTotalsText { get => _previewTotalsText; private set => SetProperty(ref _previewTotalsText, value); }
    public string PreviewTrashHeader => _s.Format("cleanup.preview.willTrash", ExecutableCount);
    public string PreviewBlockedHeader => _s.Format("cleanup.preview.blocked", BlockedCount);
    public string NoticeText { get => _noticeText; private set => SetProperty(ref _noticeText, value); }
    public bool HasNotice => _noticeText.Length > 0;

    public string ConfirmButtonText => _s["cleanup.confirm"];
    public string CancelButtonText => _s["cleanup.cancel"];
    public string RecheckButtonText => _s["cleanup.recheck"];
    public string StopButtonText => _s["cleanup.stop"];
    public string DoneButtonText => _s["cleanup.done"];
    public string PlanningText => _s["cleanup.planning"];

    public string ProgressText { get => _progressText; private set => SetProperty(ref _progressText, value); }
    public string ExecutingTitle => _s["cleanup.executing.title"];

    public string ResultTitle => IsAllSkipped ? _s["cleanup.result.titleNone"] : _s["cleanup.result.title"];
    /// <summary>
    /// True when a run finished but moved nothing to the Recycle Bin (every item skipped, failed or not attempted).
    /// The results screen then shows a neutral title with no success tick or "moved" toast.
    /// </summary>
    public bool IsAllSkipped => _report is { } r && r.Trashed.Count == 0;
    public bool HasTrashed => !IsAllSkipped;
    /// <summary>Bytes actually freed by the finished run, for the view's count-up. 0 until a run finishes.</summary>
    public long FreedBytes => _report?.FreedBytes ?? 0;
    /// <summary>Short confirmation shown in the finished-state toast.</summary>
    public string ToastText => _s["cleanup.toast"];
    public string ResultSummaryText { get => _resultSummaryText; private set => SetProperty(ref _resultSummaryText, value); }
    public string AuditFailureText { get => _auditFailureText; private set => SetProperty(ref _auditFailureText, value); }
    public bool HasAuditFailure => _auditFailureText.Length > 0;

    public string FailureTitle => _s["cleanup.failed.title"];
    public string FailureText { get => _failureText; private set => SetProperty(ref _failureText, value); }

    // MARK: Flow

    /// <summary>idle | finished | failed → planning → previewing, for the given user selection.</summary>
    public async Task ReviewAsync(IReadOnlyList<ScanItem> items, SelectionMode mode = SelectionMode.Individual,
        IReadOnlySet<string>? bulkIds = null)
    {
        if (_stage is not (CleanupStage.Idle or CleanupStage.Finished or CleanupStage.Failed)) return;
        if (items.Count == 0) return;
        _items = items.ToList();
        _mode = mode;
        _bulkIds = bulkIds is null ? null : new HashSet<string>(bulkIds, StringComparer.Ordinal); // private copy
        _auditFailureText = string.Empty;
        await MakePlanAsync(notice: null);
    }

    /// <summary>previewing → planning → previewing, for the same items. The old plan is abandoned (it expires).</summary>
    public async Task RecheckAsync()
    {
        if (_stage != CleanupStage.Previewing) return;
        await MakePlanAsync(notice: null);
    }

    private async Task MakePlanAsync(string? notice)
    {
        _planGeneration++;
        int generation = _planGeneration;
        SetStage(CleanupStage.Planning);
        var items = _items;
        var mode = _mode;
        var bulkIds = _bulkIds;
        _planCts?.Cancel();                 // a newer plan supersedes the one still walking
        var planCts = new CancellationTokenSource();
        _planCts = planCts;
        var planToken = planCts.Token;

        CleanupPlan plan;
        try
        {
            // "Select all Safe" plans as Bulk so the engine's bulk gate runs (#213 L5); hand-ticked items are Individual.
            plan = await Task.Run(() => _source.Plan(items, mode, planToken, bulkIds), planToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            // Dismissed, superseded, a new scan or app close: nothing was planned, so this is Idle, not Failed.
            _dispatch(() => { if (generation == _planGeneration && _stage == CleanupStage.Planning) Dismiss(); });
            return;
        }
        catch (Exception ex)
        {
            _dispatch(() =>
            {
                if (generation == _planGeneration && _stage == CleanupStage.Planning)
                    Fail(_s.Format("cleanup.error.generic", ex.Message), audit: false);
            });
            return;
        }
        finally
        {
            if (ReferenceEquals(_planCts, planCts)) _planCts = null;
        }

        // Cancelled during the last item walk: Plan() returned a full result anyway. Discard it like any other cancel (#260).
        if (planToken.IsCancellationRequested)
        {
            _dispatch(() => { if (generation == _planGeneration && _stage == CleanupStage.Planning) Dismiss(); });
            return;
        }

        _dispatch(() =>
        {
            // Dismissed or superseded while planning: drop the result instead of re-opening the sheet.
            if (generation != _planGeneration || _stage != CleanupStage.Planning) return;
            _plan = plan;
            NoticeText = notice ?? string.Empty;
            BuildPreview(plan);
            SetStage(CleanupStage.Previewing);
        });
    }

    private void BuildPreview(CleanupPlan plan)
    {
        PreviewTrashRows.Clear();
        PreviewBlockedRows.Clear();
        foreach (var entry in plan.Entries)
        {
            var row = new CleanupPlanRow(entry, _s);
            if (entry.IsExecutable) PreviewTrashRows.Add(row);
            else PreviewBlockedRows.Add(row);
        }
        PreviewTotalsText = _s.Format("cleanup.preview.totals", Bytes.Human(plan.ReclaimableBytes), ExecutableCount);
        RaisePreviewDerived();
    }

    /// <summary>previewing → executing → finished | failed | previewing(expired). Passes the stored plan unchanged.</summary>
    public async Task ConfirmAsync()
    {
        if (_stage != CleanupStage.Previewing || _plan is not { } plan || plan.ExecutableEntries.Count == 0) return;

        _executeCts?.Dispose();
        _executeCts = new CancellationTokenSource();
        var ct = _executeCts.Token;
        ProgressText = _s.Format("cleanup.progress", 0, plan.Entries.Count, string.Empty);
        SetStage(CleanupStage.Executing);

        void OnProgress(CleanupProgress p) =>
            _dispatch(() => ProgressText = _s.Format("cleanup.progress", p.Done, p.Total, p.CurrentPath ?? string.Empty));

        try
        {
            var report = await Task.Run(() => _source.Execute(plan, OnProgress, ct), ct).ConfigureAwait(false);
            _dispatch(() => FinishRun(report, plan));
        }
        catch (CleanupException ex) when (ex.Kind == CleanupErrorKind.PlanExpired)
        {
            // Never auto-execute: show a fresh preview and make the user confirm again.
            await MakePlanAsync(notice: _s["cleanup.notice.expired"]);
        }
        catch (CleanupException ex) when (ex.Kind == CleanupErrorKind.AuditLogUnavailable)
        {
            _dispatch(() => Fail(_s.Format("cleanup.error.audit", ex.Message), audit: true));
        }
        catch (OperationCanceledException)
        {
            // Cancelled before any item ran (between the slot wait and the loop): nothing happened, back to preview.
            _dispatch(() => { if (_stage == CleanupStage.Executing) SetStage(CleanupStage.Previewing); });
        }
        catch (Exception ex)
        {
            _dispatch(() => Fail(_s.Format("cleanup.error.generic", ex.Message), audit: false));
        }
    }

    private void FinishRun(CleanupReport report, CleanupPlan plan)
    {
        _report = report;
        ResultRows.Clear();
        var byId = plan.Entries.ToDictionary(e => e.Item.Id, e => e.Item, StringComparer.Ordinal);
        foreach (var result in report.Results)
        {
            byId.TryGetValue(result.ItemId, out var item);
            ResultRows.Add(new CleanupResultRow(result, item, _s));
        }

        int trashed = report.Trashed.Count;
        int skipped = report.Results.Count(r => r.Outcome is CleanupOutcome.Skipped);
        int failed = report.Results.Count(r => r.Outcome is CleanupOutcome.Failed);
        string summary = _s.Format("cleanup.result.summary", trashed, Bytes.Human(report.FreedBytes), skipped, failed);
        ResultSummaryText = IsAllSkipped ? _s["cleanup.result.noneHint"] + " " + summary : summary;
        AuditFailureText = report.AuditFailure is { } msg ? _s.Format("cleanup.result.auditFailure", msg) : string.Empty;
        OnPropertyChanged(nameof(HasAuditFailure));
        OnPropertyChanged(nameof(FreedBytes));
        OnPropertyChanged(nameof(IsAllSkipped));
        OnPropertyChanged(nameof(HasTrashed));
        OnPropertyChanged(nameof(ResultTitle));
        SetStage(CleanupStage.Finished);
    }

    private void Fail(string message, bool audit)
    {
        FailureText = message;
        AuditFailureText = audit ? message : string.Empty;
        OnPropertyChanged(nameof(HasAuditFailure));
        SetStage(CleanupStage.Failed);
    }

    /// <summary>Cancels a plan still walking the disk (new scan, app close). The flow returns to Idle.</summary>
    public void CancelPlanning() => _planCts?.Cancel();

    /// <summary>Cancels the run; the engine marks the rest notAttempted (honoured between items).</summary>
    public void Stop() => _executeCts?.Cancel();

    /// <summary>→ idle. Not allowed while executing.</summary>
    public void Dismiss()
    {
        if (_stage == CleanupStage.Executing) return;
        _planCts?.Cancel();
        _planGeneration++;
        _plan = null;
        _report = null;
        _items = Array.Empty<ScanItem>();
        NoticeText = string.Empty;
        FailureText = string.Empty;
        AuditFailureText = string.Empty;
        PreviewTrashRows.Clear();
        PreviewBlockedRows.Clear();
        ResultRows.Clear();
        OnPropertyChanged(nameof(HasAuditFailure));
        SetStage(CleanupStage.Idle);
    }

    public void SetLanguage(AppLanguage language)
    {
        if (_language == language) return;
        _language = language;
        _s = Strings.For(language);
        // Rebuild any rows already shown in the new language.
        if (_plan is { } plan && _stage == CleanupStage.Previewing) BuildPreview(plan);
        if (_report is { } report && _plan is { } p && _stage == CleanupStage.Finished) FinishRun(report, p);
        OnPropertyChanged(string.Empty);
    }

    private void SetStage(CleanupStage stage)
    {
        if (_stage == stage) { RaiseStageDerived(); return; }
        _stage = stage;
        RaiseStageDerived();
    }

    private void RaiseStageDerived()
    {
        OnPropertyChanged(nameof(Stage));
        OnPropertyChanged(nameof(IsIdle));
        OnPropertyChanged(nameof(IsPlanning));
        OnPropertyChanged(nameof(IsPreviewing));
        OnPropertyChanged(nameof(IsExecuting));
        OnPropertyChanged(nameof(IsFinished));
        OnPropertyChanged(nameof(IsFailed));
        OnPropertyChanged(nameof(IsActive));
        OnPropertyChanged(nameof(HasNotice));
        RaisePreviewDerived();
        ConfirmCommand.RaiseCanExecuteChanged();
        CloseCommand.RaiseCanExecuteChanged();
        StopCommand.RaiseCanExecuteChanged();
        RecheckCommand.RaiseCanExecuteChanged();
    }

    private void RaisePreviewDerived()
    {
        OnPropertyChanged(nameof(ExecutableCount));
        OnPropertyChanged(nameof(BlockedCount));
        OnPropertyChanged(nameof(HasExecutable));
        OnPropertyChanged(nameof(HasBlocked));
        OnPropertyChanged(nameof(PreviewTrashHeader));
        OnPropertyChanged(nameof(PreviewBlockedHeader));
    }
}
