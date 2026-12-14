using System.Globalization;
using DiskKeeperApp.ViewModels.Localization;

namespace DiskKeeperApp.ViewModels.Presentation;

/// <summary>
/// Display name for a Codex per-day session folder. The rule matches <c>sessions\yyyy\MM\dd</c> and the scanner
/// names the item after its last path component ("14"); this builds "Codex sessions · 14 Dec 2026" instead.
/// </summary>
public static class CodexSessionName
{
    public const string RuleId = "codex.sessions";

    /// <summary>The day encoded in the last three path components, or null when they are not a valid date.</summary>
    public static DateOnly? TryParseDay(string path)
    {
        var parts = path.Split(new[] { '\\', '/' }, StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length < 3) return null;
        string y = parts[^3], m = parts[^2], d = parts[^1];
        if (y.Length != 4 || m.Length != 2 || d.Length != 2) return null;
        if (!int.TryParse(y, NumberStyles.None, CultureInfo.InvariantCulture, out int yy)
            || !int.TryParse(m, NumberStyles.None, CultureInfo.InvariantCulture, out int mm)
            || !int.TryParse(d, NumberStyles.None, CultureInfo.InvariantCulture, out int dd)) return null;
        if (yy < 1 || mm < 1 || mm > 12 || dd < 1 || dd > DateTime.DaysInMonth(yy, mm)) return null;
        return new DateOnly(yy, mm, dd);
    }

    /// <summary>Localized name, or null when the path is not a day folder (the caller keeps the folder name).</summary>
    public static string? TryFormat(string path, Strings s)
    {
        var day = TryParseDay(path);
        if (day is null) return null;
        var date = s.Language == AppLanguage.Vietnamese
            ? day.Value.ToString("dd/MM/yyyy", CultureInfo.InvariantCulture)
            : day.Value.ToString("d MMM yyyy", CultureInfo.GetCultureInfo("en-US"));
        return s.Format("codex.sessions.name", date);
    }
}
