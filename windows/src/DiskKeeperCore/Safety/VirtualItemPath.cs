namespace DiskKeeperCore.Safety;

/// <summary>
/// Paths for virtual scan items: things with no file behind them (Docker images, volumes, build cache).
/// They use a reserved UNC host so the path is syntactically absolute (<see cref="WindowsPath.IsAbsolute"/>)
/// yet never names a real file, and the engine routes them past the filesystem guard to the owning scanner.
/// Form: <c>\\aidiskkeeper-virtual\&lt;namespace&gt;\&lt;rest...&gt;</c>. Port of the macOS
/// <c>VirtualItemPath</c> (<c>/.aidiskkeeper-virtual/&lt;namespace&gt;/...</c>).
/// </summary>
public static class VirtualItemPath
{
    /// <summary>Reserved UNC host. Lower-case so it equals its own folded key component.</summary>
    public const string Host = "aidiskkeeper-virtual";

    /// <summary>Builds an absolute virtual path under <paramref name="ns"/> from already-safe components.</summary>
    public static string Make(string ns, params string[] rest)
    {
        var parts = new List<string>(rest.Length + 2) { Host, ns };
        foreach (var r in rest) parts.Add(Sanitize(r));
        return @"\\" + string.Join(@"\", parts);
    }

    /// <summary>
    /// True (and the namespace) when <paramref name="path"/> is a virtual path. The namespace is the first
    /// component after the host, folded to its comparison key.
    /// </summary>
    public static bool TryParse(string path, out string ns)
    {
        ns = string.Empty;
        var comps = WindowsPath.KeyComponents(path);
        if (comps.Count < 2 || !string.Equals(comps[0], Host, StringComparison.Ordinal)) return false;
        ns = comps[1];
        return true;
    }

    /// <summary>A component may not carry a path separator; replace any with '_' so ids stay stable.</summary>
    private static string Sanitize(string component)
        => component.Replace('\\', '_').Replace('/', '_');
}
