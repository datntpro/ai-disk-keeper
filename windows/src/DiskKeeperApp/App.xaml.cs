using Microsoft.UI.Xaml;

namespace DiskKeeperApp;

/// <summary>Unpackaged WinUI 3 app entry point. Opens the single read-only scan window.</summary>
public partial class App : Application
{
    private Window? _window;

    public App()
    {
        UnhandledException += (_, e) => { try { File.AppendAllText(@"C:\Users\Public\adk-crash.txt", "UNHANDLED: " + e.Exception + "\n" + e.Message + "\n"); } catch { } };
        InitializeComponent();
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        // TEMP-DIAG (remove before merge): capture the startup exception for the Store smoke job.
        try { _window = new MainWindow(); _window.Activate(); }
        catch (Exception ex) { File.WriteAllText(@"C:\Users\Public\adk-crash.txt", ex.ToString()); throw; }
    }
}
