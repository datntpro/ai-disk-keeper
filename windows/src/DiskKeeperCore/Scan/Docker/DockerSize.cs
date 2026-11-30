using System.Globalization;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Parses the human-readable byte sizes Docker prints (base-1000 SI units: <c>B</c>, <c>kB</c>, <c>MB</c>,
/// <c>GB</c>, <c>TB</c>, <c>PB</c>), e.g. <c>"1.753GB"</c> or <c>"0B"</c>. Returns null for anything it does
/// not recognise. Port of the macOS <c>DockerSize</c> reader.
/// </summary>
public static class DockerSize
{
    public static long? ParseBytes(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var s = text.Trim();

        int i = 0;
        while (i < s.Length && (char.IsDigit(s[i]) || s[i] == '.' || s[i] == '-')) i++;
        var number = s.Substring(0, i).Trim();
        var unit = s.Substring(i).Trim().ToUpperInvariant();

        if (!double.TryParse(number, NumberStyles.Float, CultureInfo.InvariantCulture, out double value))
            return null;

        double multiplier = unit switch
        {
            "" or "B" => 1,
            "KB" => 1e3,
            "MB" => 1e6,
            "GB" => 1e9,
            "TB" => 1e12,
            "PB" => 1e15,
            _ => -1,
        };
        if (multiplier < 0) return null;

        double bytes = value * multiplier;
        if (bytes < 0 || double.IsNaN(bytes) || bytes > long.MaxValue) return null;
        return (long)bytes;
    }
}
