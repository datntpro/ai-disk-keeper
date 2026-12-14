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
        UnhandledException += (_, e) => ScreenshotDriver.ReportCrash(e.Exception);
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        _window = new MainWindow();
        _window.Activate();
    }
}
