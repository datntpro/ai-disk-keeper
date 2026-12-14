using DiskKeeperApp.ViewModels;
using Microsoft.UI.Xaml.Controls;

namespace DiskKeeperApp;

/// <summary>Content of the tier-legend flyout (#204). The host assigns <see cref="ViewModel"/>.</summary>
public sealed partial class TierLegendFlyout : UserControl
{
    private ScanViewModel? _viewModel;

    public TierLegendFlyout() => InitializeComponent();

    public ScanViewModel? ViewModel
    {
        get => _viewModel;
        set
        {
            _viewModel = value;
            Bindings.Update();
        }
    }
}
