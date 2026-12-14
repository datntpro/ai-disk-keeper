using System.Diagnostics;
using DiskKeeperCore.Safety;

namespace DiskKeeperApp.ViewModels.Settings;

/// <summary>
/// "Open in Explorer": shows an item in File Explorer so the user can look at it before cleaning. Only ever
/// launches <c>explorer.exe</c> with a single argument (via <see cref="ProcessStartInfo.ArgumentList"/>, so
/// there is no shell and no quoting to get wrong) and never deletes or moves anything. Virtual items (Docker
/// images and volumes) have no file behind them and are refused.
/// </summary>
public static class ExplorerReveal
{
    /// <summary>True when <paramref name="path"/> names a real, absolute location that Explorer can show.</summary>
    public static bool CanReveal(string? path)
    {
        if (string.IsNullOrWhiteSpace(path)) return false;
        if (!WindowsPath.IsAbsolute(path)) return false;
        if (VirtualItemPath.TryParse(path, out _)) return false;
        foreach (var c in path)
            if (c == '"' || char.IsControl(c)) return false;
        return true;
    }

    /// <summary>
    /// The launch description: <c>explorer.exe /select,"&lt;path&gt;"</c> when <paramref name="select"/> is set
    /// (highlight the item in its parent), otherwise <c>explorer.exe "&lt;path&gt;"</c> (open the folder).
    /// Null when the path is refused.
    /// </summary>
    public static ProcessStartInfo? BuildStartInfo(string? path, bool select = true)
    {
        if (!CanReveal(path)) return null;
        var info = new ProcessStartInfo { FileName = ExplorerExe(), UseShellExecute = false };
        // One quoted argument, built by hand: explorer.exe splits its command line on commas outside quotes, so
        // "/select,<path>" with the quotes around the path keeps a comma in the path part of the target. A '"' in
        // the path is already refused by CanReveal, so the quoting cannot be broken out of.
        // A trailing backslash would escape the closing quote, so double it (standard command-line quoting).
        var quoted = "\"" + path + (path!.EndsWith('\\') ? "\\" : string.Empty) + "\"";
        info.Arguments = select ? "/select," + quoted : quoted;
        return info;
    }

    /// <summary>
    /// Shows the item in Explorer. If it no longer exists, opens its nearest existing parent folder instead.
    /// Returns false when refused or when Explorer could not be started.
    /// </summary>
    public static bool Reveal(string? path)
    {
        if (!OperatingSystem.IsWindows() || !CanReveal(path)) return false;
        try
        {
            ProcessStartInfo? info;
            if (File.Exists(path) || Directory.Exists(path))
                info = BuildStartInfo(path, select: true);
            else
            {
                var parent = System.IO.Path.GetDirectoryName(path!.TrimEnd('\\', '/'));
                while (!string.IsNullOrEmpty(parent) && !Directory.Exists(parent))
                    parent = System.IO.Path.GetDirectoryName(parent);
                info = BuildStartInfo(parent, select: false);
            }
            if (info is null) return false;
            // True means Explorer was started; it may still be unable to show a very long or \\?\ path.
            using var process = Process.Start(info);
            return true;
        }
        catch (Exception)
        {
            return false;
        }
    }

    private static string ExplorerExe()
    {
        var windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        return string.IsNullOrEmpty(windows) ? "explorer.exe" : System.IO.Path.Combine(windows, "explorer.exe");
    }
}
