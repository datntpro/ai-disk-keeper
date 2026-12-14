using DiskKeeperApp.ViewModels;
using Microsoft.UI.Xaml.Controls;

namespace DiskKeeperApp;

/// <summary>Detail pane for the selected item (#203, #205). The host assigns <see cref="ViewModel"/>.</summary>
public sealed partial class ItemDetailPane : UserControl
{
    private ScanViewModel? _viewModel;

    public ItemDetailPane() => InitializeComponent();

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
