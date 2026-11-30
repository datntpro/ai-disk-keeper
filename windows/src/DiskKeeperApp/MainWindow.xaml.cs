using DiskKeeperApp.ViewModels;
using DiskKeeperApp.ViewModels.Scan;
using Microsoft.UI.Xaml;

namespace DiskKeeperApp;

/// <summary>
/// The single window of the v4 app: a read-only scan view. It owns the <see cref="ScanViewModel"/> and
/// marshals the view-model's updates onto the UI thread via the window's dispatcher.
/// </summary>
public sealed partial class MainWindow : Window
{
    public ScanViewModel ViewModel { get; }

    public MainWindow()
    {
        InitializeComponent();
        Title = "AI Disk Keeper";
        ViewModel = new ScanViewModel(
            sourceFactory: () => new ScanEngineSource(RealScan.CreateEngine()),
            dispatch: action => DispatcherQueue.TryEnqueue(() => action()));
    }
}
