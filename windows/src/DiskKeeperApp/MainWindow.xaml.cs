using DiskKeeperApp.ViewModels.Localization;
using Microsoft.UI.Xaml;

namespace DiskKeeperApp;

/// <summary>The single app window; it just hosts the <see cref="MainView"/> read-only scan view.</summary>
public sealed partial class MainWindow : Window
{
    public MainWindow()
    {
        InitializeComponent();
        Title = "AI Disk Keeper";

        // ADK_THEME=light|dark forces the theme (screenshot tooling); unset follows the system.
        if (AppOverrides.ParseTheme(Environment.GetEnvironmentVariable(AppOverrides.ThemeVariable)) is { } theme
            && Content is FrameworkElement root)
            root.RequestedTheme = theme == "dark" ? ElementTheme.Dark : ElementTheme.Light;

#if ADK_SCREENSHOTS
        // Screenshot builds only: full-screen so the capture is exactly the app, with no desktop strip.
        if (ScreenshotDriver.RequestedShot is not null)
            AppWindow.SetPresenter(Microsoft.UI.Windowing.AppWindowPresenterKind.FullScreen);
#endif
    }
}
