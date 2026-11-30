using DiskKeeperApp.ViewModels;
using DiskKeeperApp.ViewModels.Scan;
using Microsoft.UI.Xaml.Controls;

namespace DiskKeeperApp;

/// <summary>
/// The read-only scan view: a sidebar that groups items by tool and by category, and a list of items with
/// their tier, size, flags and explanation. It owns the <see cref="ScanViewModel"/> and marshals the
/// view-model's updates onto the UI thread via this control's dispatcher. Lives in a UserControl (not the
/// Window) because WinUI compiled bindings require a FrameworkElement root.
/// </summary>
public sealed partial class MainView : UserControl
{
    public ScanViewModel ViewModel { get; }

    public MainView()
    {
        InitializeComponent();
        ViewModel = new ScanViewModel(
            sourceFactory: () => new ScanEngineSource(RealScan.CreateEngine()),
            dispatch: action => DispatcherQueue.TryEnqueue(() => action()),
            cleanupSource: RealCleanup.CreateSource());
    }
}
