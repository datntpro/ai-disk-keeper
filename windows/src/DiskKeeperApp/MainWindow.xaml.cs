using Microsoft.UI.Xaml;

namespace DiskKeeperApp;

/// <summary>The single app window; it just hosts the <see cref="MainView"/> read-only scan view.</summary>
public sealed partial class MainWindow : Window
{
    public MainWindow()
    {
        InitializeComponent();
        Title = "AI Disk Keeper";
    }
}
