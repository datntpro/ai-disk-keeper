using DiskKeeperApp.ViewModels;
using Microsoft.UI.Xaml.Controls;

namespace DiskKeeperApp;

/// <summary>
/// First-run panel (#204). Presentation only: the host assigns <see cref="ViewModel"/> once the view-model
/// exists, and every string and command comes from it.
/// </summary>
public sealed partial class FirstRunView : UserControl
{
    private ScanViewModel? _viewModel;

    public FirstRunView() => InitializeComponent();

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
