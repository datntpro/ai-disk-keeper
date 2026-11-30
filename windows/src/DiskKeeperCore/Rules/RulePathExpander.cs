using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Rules;

/// <summary>
/// Expands rule path/protect templates against a Windows environment. Supported roots: <c>~</c> /
/// <c>%USERPROFILE%</c>, <c>%APPDATA%</c>, <c>%LOCALAPPDATA%</c>, <c>%PROGRAMDATA%</c>, <c>%TEMP%</c> /
/// <c>%TMP%</c>, and <c>${NAME}</c> / <c>${NAME:-FALLBACK}</c> environment variables.
/// A template whose variable is unset and has no fallback is <i>unavailable on this machine</i> (returns null).
/// </summary>
public static class RulePathExpander
{
    public static string? ExpandPath(WindowsEnvironment env, string template) => Expand(env, template);

    /// <summary>Protect templates allow glob characters; otherwise identical to <see cref="ExpandPath"/>.</summary>
    public static string? ExpandProtect(WindowsEnvironment env, string template) => Expand(env, template);

    private static string? Expand(WindowsEnvironment env, string template)
    {
        if (string.IsNullOrEmpty(template)) return null;

        // ${NAME} or ${NAME:-FALLBACK} must be the leading token.
        if (template.StartsWith("${", StringComparison.Ordinal))
        {
            int close = template.IndexOf('}');
            if (close < 0) return null;
            var inner = template.Substring(2, close - 2);
            var tail = template.Substring(close + 1);
            string name;
            string? fallback = null;
            int sep = inner.IndexOf(":-", StringComparison.Ordinal);
            if (sep >= 0)
            {
                name = inner.Substring(0, sep);
                fallback = inner.Substring(sep + 2);
            }
            else
            {
                name = inner;
            }
            if (env.Variables.TryGetValue(name, out var value) && IsUsableEnvValue(value))
                return value + tail;
            if (fallback is not null)
                return Expand(env, fallback + tail);
            return null; // unset, no fallback
        }

        (string token, string baseDir)[] roots =
        {
            ("%USERPROFILE%", env.UserProfile),
            ("~", env.UserProfile),
            ("$HOME", env.UserProfile),
            ("%APPDATA%", env.AppData),
            ("%LOCALAPPDATA%", env.LocalAppData),
            ("%PROGRAMDATA%", env.ProgramData),
            ("%TEMP%", env.Temp),
            ("%TMP%", env.Temp),
            ("$TMPDIR", env.Temp),
        };
        foreach (var (token, baseDir) in roots)
        {
            if (template == token) return baseDir;
            if (template.StartsWith(token + "\\", StringComparison.Ordinal)
                || template.StartsWith(token + "/", StringComparison.Ordinal))
                return baseDir + template.Substring(token.Length);
        }

        if (WindowsPath.IsAbsolute(template)) return template;
        return null;
    }

    private static bool IsUsableEnvValue(string value)
        => WindowsPath.IsAbsolute(value) && !WindowsPath.ContainsNul(value) && !WindowsPath.ContainsParentReference(value);

    /// <summary>True if <paramref name="path"/> lies within the user profile or the temp directory.</summary>
    public static bool IsInsideAllowedRoots(WindowsEnvironment env, string path)
    {
        var key = WindowsPath.KeyComponents(path);
        return StartsWith(key, WindowsPath.KeyComponents(env.UserProfile))
            || StartsWith(key, WindowsPath.KeyComponents(env.Temp));
    }

    private static bool StartsWith(IReadOnlyList<string> whole, IReadOnlyList<string> prefix)
    {
        if (prefix.Count > whole.Count) return false;
        for (int i = 0; i < prefix.Count; i++)
            if (!string.Equals(whole[i], prefix[i], StringComparison.Ordinal)) return false;
        return true;
    }
}
