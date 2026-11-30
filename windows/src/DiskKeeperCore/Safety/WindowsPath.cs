using System.Text;

namespace DiskKeeperCore.Safety;

/// <summary>
/// Pure, syscall-free path helpers for Windows paths. Separators (<c>\</c> and <c>/</c>) are treated
/// alike; comparison is case-insensitive (NTFS default) and Unicode-NFC folded.
/// Port of the macOS <c>PathNormalization</c> / <c>PathCanonicalizer</c> semantics, adapted to Windows.
/// </summary>
public static class WindowsPath
{
    public static bool ContainsNul(string path) => path.IndexOf('\0') >= 0;

    /// <summary>Absolute = drive-letter rooted (<c>C:\</c>) or a UNC path (<c>\\server\share</c>).</summary>
    public static bool IsAbsolute(string path)
    {
        if (string.IsNullOrEmpty(path)) return false;
        if (path.Length >= 2 && (path[0] == '\\' || path[0] == '/') && (path[1] == '\\' || path[1] == '/'))
            return true; // UNC
        if (path.Length >= 3 && IsDriveLetter(path[0]) && path[1] == ':' &&
            (path[2] == '\\' || path[2] == '/'))
            return true;
        return false;
    }

    private static bool IsDriveLetter(char c) => (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');

    /// <summary>True if any component is exactly "..".</summary>
    public static bool ContainsParentReference(string path)
    {
        foreach (var c in RawComponents(path))
            if (c == "..") return true;
        return false;
    }

    private static IEnumerable<string> RawComponents(string path)
    {
        var parts = path.Split(new[] { '\\', '/' }, StringSplitOptions.None);
        foreach (var p in parts)
            if (p.Length > 0 && p != ".") yield return p;
    }

    /// <summary>
    /// Lexically normalized path for display and ids: components joined by <c>\</c>, <c>.</c> dropped,
    /// duplicate separators collapsed, no trailing separator. Case is preserved; no filesystem access.
    /// </summary>
    public static string Lexical(string path)
    {
        var comps = RawComponents(path).ToList();
        if (comps.Count == 0) return path;
        // A drive-letter root ("C:") keeps its trailing separator so the result stays absolute.
        if (comps[0].Length == 2 && IsDriveLetter(comps[0][0]) && comps[0][1] == ':')
        {
            var rest = comps.Count > 1 ? "\\" + string.Join("\\", comps.Skip(1)) : "\\";
            return comps[0] + rest;
        }
        // UNC: lead with a double backslash.
        if (IsAbsolute(path) && (path[0] == '\\' || path[0] == '/'))
            return "\\\\" + string.Join("\\", comps);
        return string.Join("\\", comps);
    }

    public static IReadOnlyList<string> Components(string path) => RawComponents(path).ToList();

    /// <summary>Canonical comparison key: case-folded (invariant lower) and NFC-normalized components.</summary>
    public static IReadOnlyList<string> KeyComponents(string path)
    {
        var result = new List<string>();
        foreach (var c in RawComponents(path))
            result.Add(Fold(c));
        return result;
    }

    /// <summary>Case-fold and NFC-normalize one component for comparison.</summary>
    public static string Fold(string component)
        => component.Normalize(NormalizationForm.FormC).ToLowerInvariant();
}
