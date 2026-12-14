namespace DiskKeeperApp.ViewModels.Localization;

/// <summary>The two languages the Windows UI ships with, matching the macOS app (English + Vietnamese).</summary>
public enum AppLanguage
{
    English,
    Vietnamese,
}

/// <summary>
/// Environment overrides used by the screenshot tooling (<c>ADK_LANG</c>, <c>ADK_THEME</c>). They only pick
/// the starting language / theme; an unset or unrecognised value changes nothing.
/// </summary>
public static class AppOverrides
{
    public const string LanguageVariable = "ADK_LANG";
    public const string ThemeVariable = "ADK_THEME";

    /// <summary><c>en</c>/<c>vi</c> (case-insensitive, optional region such as <c>vi-VN</c>) → the language, else null.</summary>
    public static AppLanguage? ParseLanguage(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var v = value.Trim();
        var dash = v.IndexOfAny(new[] { '-', '_' });
        if (dash > 0) v = v.Substring(0, dash);
        return v.ToLowerInvariant() switch
        {
            "en" => AppLanguage.English,
            "vi" => AppLanguage.Vietnamese,
            _ => null,
        };
    }

    /// <summary><c>light</c>/<c>dark</c> (case-insensitive) → the normalised name, else null (follow the system).</summary>
    public static string? ParseTheme(string? value) => value?.Trim().ToLowerInvariant() switch
    {
        "light" => "light",
        "dark" => "dark",
        _ => null,
    };
}
