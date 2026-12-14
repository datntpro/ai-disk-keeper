using Microsoft.UI.Xaml;

namespace DiskKeeperApp;

/// <summary>Unpackaged WinUI 3 app entry point. Opens the single read-only scan window.</summary>
public partial class App : Application
{
    private Window? _window;

    public App()
    {
        InitializeComponent();
        // Screenshot runs only: report a crash through the ready file so the capture script can show why.
#if ADK_SCREENSHOTS
        UnhandledException += (_, e) => ScreenshotDriver.ReportCrash(e.Exception);
#endif
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        _window = new MainWindow();
        _window.Activate();
    }
}
