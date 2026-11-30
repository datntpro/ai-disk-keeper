using System.Globalization;

namespace DiskKeeperApp.ViewModels.Presentation;

/// <summary>Human-readable byte sizes, 1024-based, matching the <c>adk-scan</c> CLI output.</summary>
public static class Bytes
{
    private static readonly string[] Units = { "B", "KB", "MB", "GB", "TB", "PB" };

    public static string Human(long bytes)
    {
        if (bytes < 1024) return $"{bytes} B";
        double n = bytes;
        int u = 0;
        while (n >= 1024 && u < Units.Length - 1) { n /= 1024; u++; }
        return string.Format(CultureInfo.InvariantCulture, "{0:0.0} {1}", n, Units[u]);
    }
}
