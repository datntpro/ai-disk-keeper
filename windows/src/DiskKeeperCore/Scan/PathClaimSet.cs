using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Tracks claimed paths so no two scan items overlap: a path is refused when it equals, lies inside, or
/// contains an already-claimed path. Comparison uses case-folded key components
/// (<see cref="WindowsPath.KeyComponents"/>). Not thread-safe; the engine drives it from one task.
/// Port of the macOS <c>PathClaimSet</c>.
/// </summary>
public sealed class PathClaimSet
{
    private readonly List<IReadOnlyList<string>> _claims = new();

    /// <summary>Claims <paramref name="path"/>. Returns true when added, false when it overlaps a claim.</summary>
    public bool Claim(string path)
    {
        var key = WindowsPath.KeyComponents(path);
        foreach (var existing in _claims)
            if (Overlaps(existing, key))
                return false;
        _claims.Add(key);
        return true;
    }

    private static bool Overlaps(IReadOnlyList<string> a, IReadOnlyList<string> b)
        => IsPrefixOrEqual(a, b) || IsPrefixOrEqual(b, a);

    private static bool IsPrefixOrEqual(IReadOnlyList<string> prefix, IReadOnlyList<string> of)
    {
        if (prefix.Count > of.Count) return false;
        for (int i = 0; i < prefix.Count; i++)
            if (!string.Equals(prefix[i], of[i], StringComparison.Ordinal)) return false;
        return true;
    }
}
