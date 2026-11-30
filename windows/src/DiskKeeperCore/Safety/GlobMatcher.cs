namespace DiskKeeperCore.Safety;

/// <summary>
/// Matches one path component against a glob: <c>*</c>, <c>?</c>, <c>[abc]</c>, <c>[a-z]</c>, <c>[!x]</c>,
/// and <c>\</c> to escape the next character. Matching is done over already case-folded strings
/// (see <see cref="WindowsPath.Fold"/>). <c>/</c> and <c>\</c> are never matched by a wildcard here;
/// a glob only ever spans a single component. Port of the macOS component glob matcher.
/// </summary>
public static class GlobMatcher
{
    public static bool Matches(string pattern, string component)
        => MatchFrom(pattern, 0, component, 0);

    private static bool MatchFrom(string pat, int pi, string s, int si)
    {
        while (pi < pat.Length)
        {
            char pc = pat[pi];
            switch (pc)
            {
                case '*':
                    // Collapse consecutive stars.
                    while (pi < pat.Length && pat[pi] == '*') pi++;
                    if (pi == pat.Length) return true; // trailing star matches the rest
                    for (int k = si; k <= s.Length; k++)
                        if (MatchFrom(pat, pi, s, k)) return true;
                    return false;
                case '?':
                    if (si >= s.Length) return false;
                    pi++; si++;
                    break;
                case '[':
                    if (si >= s.Length) return false;
                    if (!MatchClass(pat, ref pi, s[si])) return false;
                    si++;
                    break;
                case '\\':
                    pi++;
                    if (pi >= pat.Length) return false; // dangling escape never matches
                    if (si >= s.Length || pat[pi] != s[si]) return false;
                    pi++; si++;
                    break;
                default:
                    if (si >= s.Length || pc != s[si]) return false;
                    pi++; si++;
                    break;
            }
        }
        return si == s.Length;
    }

    /// <summary>Consumes a <c>[...]</c> class starting at <paramref name="pi"/> ('['); returns whether <paramref name="c"/> is in it.</summary>
    private static bool MatchClass(string pat, ref int pi, char c)
    {
        int i = pi + 1; // after '['
        bool negate = false;
        if (i < pat.Length && (pat[i] == '!' || pat[i] == '^')) { negate = true; i++; }
        bool matched = false;
        bool first = true;
        while (i < pat.Length && (pat[i] != ']' || first))
        {
            first = false;
            char lo = pat[i];
            if (lo == '\\' && i + 1 < pat.Length) { lo = pat[++i]; }
            // range lo-hi
            if (i + 2 < pat.Length && pat[i + 1] == '-' && pat[i + 2] != ']')
            {
                char hi = pat[i + 2];
                if (hi == '\\' && i + 3 < pat.Length) { hi = pat[i + 3]; i++; }
                if (c >= lo && c <= hi) matched = true;
                i += 3;
            }
            else
            {
                if (c == lo) matched = true;
                i++;
            }
        }
        // Advance pi past the closing ']' (if present).
        if (i < pat.Length && pat[i] == ']') i++;
        pi = i;
        return negate ? !matched : matched;
    }
}
