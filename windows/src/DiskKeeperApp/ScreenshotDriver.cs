#if ADK_SCREENSHOTS
using DiskKeeperApp.ViewModels;
using DiskKeeperApp.ViewModels.Cleanup;

namespace DiskKeeperApp;

/// <summary>
/// Store-screenshot automation, active only when <c>ADK_SHOT</c> is set (it never is for a normal launch).
/// Drives the same view-model commands a person would use (scan, select safe, Clean, confirm, History) to
/// reach one named state, waits for it to settle, then writes the <c>ADK_SHOT_READY</c> file so
/// <c>windows/tools/screenshots/capture.ps1</c> can grab the screen. It adds no new way to delete anything:
/// the cleanup it triggers is the normal preview → confirm → Recycle Bin flow, run against a throwaway
/// fixture profile.
/// </summary>
internal static class ScreenshotDriver
{
    public const string ShotVariable = "ADK_SHOT";
    public const string ReadyVariable = "ADK_SHOT_READY";

    /// <summary>Marker capture.ps1 writes into the throwaway profile; without it the driver never runs.</summary>
    public const string FixtureMarker = ".adk-screenshot-fixture";

    /// <summary>The requested shot, or null unless the profile is the fake fixture profile (marker present).</summary>
    public static string? RequestedShot => IsFixtureProfile() ? Normalize(Environment.GetEnvironmentVariable(ShotVariable)) : null;

    private static string? Profile => Environment.GetEnvironmentVariable("USERPROFILE");

    private static bool IsFixtureProfile()
        => !string.IsNullOrWhiteSpace(Profile) && File.Exists(Path.Combine(Profile, FixtureMarker));

    /// <summary>The ready-file path, only if it lies inside the fake profile; otherwise empty (nothing is written).</summary>
    private static string ReadyPath()
    {
        string raw = Environment.GetEnvironmentVariable(ReadyVariable) ?? string.Empty;
        if (raw.Length == 0 || !IsFixtureProfile()) return string.Empty;
        try
        {
            string root = Path.GetFullPath(Profile!).TrimEnd('\\') + "\\";
            string full = Path.GetFullPath(raw);
            return full.StartsWith(root, StringComparison.OrdinalIgnoreCase) ? full : string.Empty;
        }
        catch { return string.Empty; }
    }

    private static string? Normalize(string? v) => string.IsNullOrWhiteSpace(v) ? null : v.Trim().ToLowerInvariant();

    /// <param name="hostStep">Reaches shots that need view code-behind (throws for an unknown shot name).</param>
    public static async Task RunAsync(ScanViewModel vm, string shot, Action<string> hostStep)
    {
        string readyPath = ReadyPath();
        try
        {
            await Task.Delay(1500); // let the window finish its first layout
            await ReachAsync(vm, shot, hostStep);
            await Task.Delay(2500); // entrance motion settles
            Signal(readyPath, "ok " + shot);
        }
        catch (Exception ex)
        {
            Signal(readyPath, "error " + shot + ": " + ex.Message);
        }
    }

    private static async Task ReachAsync(ScanViewModel vm, string shot, Action<string> hostStep)
    {
        switch (shot)
        {
            case "firstrun":
                // Nothing to do: with no settings file the first-run panel is what a new user sees.
                break;
            case "legend":
                await ScanAsync(vm);
                hostStep(shot); // opens the tier-legend flyout (needs the view's button)
                break;
            case "detail":
                await ScanAsync(vm);
                vm.SelectedRow = vm.VisibleItems.FirstOrDefault(r => r.Tier == DiskKeeperCore.Model.RiskTier.Review)
                                 ?? vm.VisibleItems[0];
                break;
            case "results":
                await ScanAsync(vm);
                break;
            case "preview":
                await ScanAsync(vm);
                await PreviewAsync(vm);
                break;
            case "history":
                await ScanAsync(vm);
                var cleanup = await PreviewAsync(vm);
                cleanup.ConfirmCommand.Execute(null);
                await WaitAsync(() => cleanup.IsFinished, "cleanup to finish");
                cleanup.CloseCommand.Execute(null);
                await WaitAsync(() => !cleanup.IsActive, "cleanup dialog to close");
                vm.ShowHistoryCommand.Execute(null);
                await Task.Delay(1500);
                break;
            default:
                hostStep(shot);
                break;
        }
    }

    private static async Task ScanAsync(ScanViewModel vm)
    {
        if (vm.ShowFirstRun) vm.DismissFirstRunCommand.Execute(null);
        await vm.RunScanAsync();
        await WaitAsync(() => !vm.IsScanning && vm.VisibleItems.Count > 0, "scan results");
    }

    private static async Task<CleanupFlowViewModel> PreviewAsync(ScanViewModel vm)
    {
        // Tick only Safe file rows one by one (the normal per-row checkbox), never whole folders.
        foreach (var row in vm.VisibleItems.ToList())
            if (row.Tier == DiskKeeperCore.Model.RiskTier.Safe && File.Exists(row.Path)) row.IsSelected = true;
        await WaitAsync(() => vm.HasSelection, "safe file rows to be selected");
        vm.CleanCommand.Execute(null);
        var cleanup = vm.Cleanup ?? throw new InvalidOperationException("cleanup is not available");
        await WaitAsync(() => cleanup.Stage == CleanupStage.Previewing, "cleanup preview");
        return cleanup;
    }

    private static async Task WaitAsync(Func<bool> condition, string what, int timeoutSeconds = 90)
    {
        var deadline = DateTime.UtcNow.AddSeconds(timeoutSeconds);
        while (!condition())
        {
            if (DateTime.UtcNow > deadline) throw new TimeoutException("timed out waiting for " + what);
            await Task.Delay(200);
        }
    }

    public static void ReportCrash(Exception? ex)
    {
        if (RequestedShot is null) return;
        string path = ReadyPath();
        Signal(path.Length == 0 ? path : path + ".crash", "crash: " + ex);
    }

    private static void Signal(string path, string text)
    {
        if (path.Length == 0) return;
        try { File.WriteAllText(path, text); } catch { /* the script times out and reports it */ }
    }
}
#endif
