using System.ComponentModel;
using DiskKeeperApp.Animations;
using DiskKeeperApp.ViewModels;
using DiskKeeperApp.ViewModels.Cleanup;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperApp.ViewModels.Presentation;
using DiskKeeperApp.ViewModels.Scan;
using Microsoft.UI.Xaml.Automation.Peers;
using DiskKeeperApp.ViewModels.Settings;
using Microsoft.UI.Xaml.Controls;

namespace DiskKeeperApp;

/// <summary>
/// The read-only scan view: a sidebar that groups items by tool and by category, and a list of items with
/// their tier, size, flags and explanation. It owns the <see cref="ScanViewModel"/> and marshals the
/// view-model's updates onto the UI thread via this control's dispatcher. Lives in a UserControl (not the
/// Window) because WinUI compiled bindings require a FrameworkElement root.
///
/// The code-behind here is presentation-only: it hosts the cleanup flow in a modal <see cref="ContentDialog"/>
/// (issue #202) driven by the flow's own state, and triggers the finished-state motion. It calls the same
/// view-model commands the old inline buttons did, so the confirm-before-clean rule and "Review is never bulk"
/// are unchanged.
/// </summary>
public sealed partial class MainView : UserControl
{
    public ScanViewModel ViewModel { get; }

    private bool _cleanupDialogOpen;
    private bool _finishedMotionPlayed;

    public MainView()
    {
        InitializeComponent();
        ViewModel = new ScanViewModel(
            sourceFactory: () => new ScanEngineSource(RealScan.CreateEngine()),
            dispatch: action => DispatcherQueue.TryEnqueue(() => action()),
            language: AppOverrides.ParseLanguage(Environment.GetEnvironmentVariable(AppOverrides.LanguageVariable))
                      ?? AppLanguage.English,
            cleanupSource: RealCleanup.CreateSource(),
            settings: new AppSettingsStore(AppSettingsStore.DefaultPath()));

        // Hand the view-model to the hosted controls (they bind to it; see FirstRunView, TierLegendFlyout, ItemDetailPane).
        FirstRunPanel.ViewModel = ViewModel;
        LegendFlyout.Content = new TierLegendFlyout { ViewModel = ViewModel };
        DetailPane.ViewModel = ViewModel;

        ViewModel.Announced += Announce;

        if (ViewModel.Cleanup is { } cleanup)
            cleanup.PropertyChanged += OnCleanupChanged;

        // App close / navigation away: stop a plan that is still walking the disk.
        Unloaded += (_, _) => ViewModel.Cleanup?.CancelPlanning();

#if ADK_SCREENSHOTS
        // Screenshot builds only (never Store/zip): reach one named state, then signal the capture script.
        if (ScreenshotDriver.RequestedShot is { } shot)
            Loaded += (_, _) => _ = ScreenshotDriver.RunAsync(ViewModel, shot,
                s => OpenShotView(s));
#endif
    }

    private void OpenShotView(string shot)
    {
        if (shot != "legend") throw new InvalidOperationException("unknown shot: " + shot);
        LegendButton.Flyout.ShowAt(LegendButton);
    }

    // --- screen-reader announcements (scan started / finished) ---

    private void Announce(string message)
    {
        var peer = FrameworkElementAutomationPeer.FromElement(this)
                   ?? FrameworkElementAutomationPeer.CreatePeerForElement(this);
        peer?.RaiseNotificationEvent(
            AutomationNotificationKind.ActionCompleted,
            AutomationNotificationProcessing.ImportantMostRecent,
            message,
            "adk.scan");
    }

    // --- scan list: stagger each row's entrance (slide + fade) ---

    private int _entranceSlot;
    private long _lastEntranceTicks;

    private void OnScanContainerChanging(ListViewBase sender, ContainerContentChangingEventArgs args)
    {
        if (args.InRecycleQueue || args.Phase != 0) return;
        // Stagger rows that realize together (the burst right after a scan) by 75ms each, but give a lone
        // realization during scrolling no delay — so scrolling never feels laggy.
        long now = Environment.TickCount64;
        if (now - _lastEntranceTicks > 180) _entranceSlot = 0;
        _lastEntranceTicks = now;
        Motion.Entrance(args.ItemContainer, _entranceSlot);
        if (_entranceSlot < 12) _entranceSlot++;
    }

    // --- cleanup flow <-> ContentDialog (#202) ---

    private void OnCleanupChanged(object? sender, PropertyChangedEventArgs e)
    {
        var cleanup = ViewModel.Cleanup;
        if (cleanup is null) return;

        SyncCleanupButtons(cleanup);
        UpdateCleanupDialog(cleanup);

        if (cleanup.IsFinished)
        {
            if (!_finishedMotionPlayed)
            {
                _finishedMotionPlayed = true;
                // Defer one tick so the newly-visible finished elements are laid out before they animate.
                DispatcherQueue.TryEnqueue(() => PlayFinishedMotion(cleanup));
            }
        }
        else
        {
            _finishedMotionPlayed = false;
        }
    }

    private async void UpdateCleanupDialog(CleanupFlowViewModel cleanup)
    {
        if (cleanup.IsActive && !_cleanupDialogOpen)
        {
            _cleanupDialogOpen = true;
            CleanupDialog.XamlRoot = XamlRoot;
            try
            {
                await CleanupDialog.ShowAsync();
            }
            finally
            {
                _cleanupDialogOpen = false;
                // The dialog closed (any route). If the flow still thinks it is open and is not mid-run,
                // dismiss it so state and UI stay in step.
                if (ViewModel.Cleanup is { IsActive: true, Stage: not CleanupStage.Executing } c)
                    c.Dismiss();
            }
        }
        else if (!cleanup.IsActive && _cleanupDialogOpen)
        {
            CleanupDialog.Hide();
        }
    }

    private void SyncCleanupButtons(CleanupFlowViewModel c)
    {
        switch (c.Stage)
        {
            case CleanupStage.Planning:
                CleanupDialog.PrimaryButtonText = string.Empty;
                CleanupDialog.SecondaryButtonText = string.Empty;
                CleanupDialog.CloseButtonText = c.CancelButtonText;
                CleanupDialog.DefaultButton = ContentDialogButton.Close;
                break;
            case CleanupStage.Previewing:
                CleanupDialog.PrimaryButtonText = c.ConfirmButtonText;
                CleanupDialog.IsPrimaryButtonEnabled = c.HasExecutable;
                CleanupDialog.SecondaryButtonText = c.RecheckButtonText;
                CleanupDialog.CloseButtonText = c.CancelButtonText;
                CleanupDialog.DefaultButton = ContentDialogButton.Primary;
                break;
            case CleanupStage.Executing:
                // No confirm, no dismissal: only Stop. Esc/light-dismiss is blocked in OnCleanupClosing.
                CleanupDialog.PrimaryButtonText = string.Empty;
                CleanupDialog.SecondaryButtonText = c.StopButtonText;
                CleanupDialog.CloseButtonText = string.Empty;
                CleanupDialog.DefaultButton = ContentDialogButton.None;
                break;
            case CleanupStage.Finished:
            case CleanupStage.Failed:
                CleanupDialog.PrimaryButtonText = string.Empty;
                CleanupDialog.SecondaryButtonText = string.Empty;
                CleanupDialog.CloseButtonText = c.DoneButtonText;
                CleanupDialog.DefaultButton = ContentDialogButton.Close;
                break;
        }
    }

    // Preview → confirm. Keep the dialog open; the flow moves itself to Executing and re-syncs the buttons.
    private void OnCleanupPrimary(ContentDialog sender, ContentDialogButtonClickEventArgs args)
    {
        var c = ViewModel.Cleanup;
        if (c is null) return;
        if (c.Stage == CleanupStage.Previewing)
        {
            args.Cancel = true;
            c.ConfirmCommand.Execute(null);
        }
    }

    // Re-check (Previewing) or Stop (Executing). Both keep the dialog open.
    private void OnCleanupSecondary(ContentDialog sender, ContentDialogButtonClickEventArgs args)
    {
        var c = ViewModel.Cleanup;
        if (c is null) return;
        args.Cancel = true;
        if (c.Stage == CleanupStage.Previewing) c.RecheckCommand.Execute(null);
        else if (c.Stage == CleanupStage.Executing) c.StopCommand.Execute(null);
    }

    // Cancel / Done → dismiss the flow and let the dialog close. Never while executing.
    private void OnCleanupClose(ContentDialog sender, ContentDialogButtonClickEventArgs args)
    {
        var c = ViewModel.Cleanup;
        if (c is null) return;
        if (c.Stage == CleanupStage.Executing)
        {
            args.Cancel = true;
            return;
        }
        c.CloseCommand.Execute(null);
    }

    // Block every dismissal route (Esc, light dismiss, back) while a run is in progress.
    private void OnCleanupClosing(ContentDialog sender, ContentDialogClosingEventArgs args)
    {
        if (ViewModel.Cleanup is { Stage: CleanupStage.Executing })
            args.Cancel = true;
    }

    private void PlayFinishedMotion(CleanupFlowViewModel cleanup)
    {
        if (!cleanup.IsFinished) return;
        // Nothing was moved: no success tick, toast or freed-size count-up.
        if (cleanup.IsAllSkipped) { FreedSizeText.Text = string.Empty; return; }
        Motion.SuccessCheck(SuccessRing, SuccessTick);
        Motion.ToastIn(CleanupToast);
        Motion.CountUpBytes(DispatcherQueue, cleanup.FreedBytes, Bytes.Human, text => FreedSizeText.Text = text);
    }
}
