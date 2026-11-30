using DiskKeeperCore.Rules;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>A path a rule's <c>match</c> produced, before sizing. Absolute, lexical.</summary>
public readonly record struct RuleCandidate(string Path, string ContainerPath, bool IsDirectory);

/// <summary>
/// Executes one rule's <c>match</c> (self / children / find) read-only, using directory listing and
/// attribute reads only — no file content, no reparse-point following. Candidates that the guard denies
/// with a hard reason are dropped (counted in <see cref="GuardDropped"/>). Port of the macOS
/// <c>CandidateExpander</c>; the macOS owner check is deferred (single-user Windows scope in v2).
/// </summary>
public sealed class CandidateExpander
{
    private readonly LoadedRule _rule;
    private readonly ProtectedPaths _guard;
    private readonly int _cap;
    private readonly CancellationToken _ct;
    private readonly List<RuleCandidate> _out = new();
    private readonly HashSet<string> _seenContainers = new(StringComparer.Ordinal);
    private bool _capped;

    public int GuardDropped { get; private set; }

    public CandidateExpander(LoadedRule rule, ProtectedPaths guard, int cap, CancellationToken ct)
    {
        _rule = rule;
        _guard = guard;
        _cap = cap;
        _ct = ct;
    }

    public IReadOnlyList<RuleCandidate> Expand()
    {
        foreach (var container in _rule.Paths)
        {
            _ct.ThrowIfCancellationRequested();
            var key = string.Join("\\", WindowsPath.KeyComponents(container));
            if (!_seenContainers.Add(key)) continue;
            ExpandContainer(container);
            if (_capped) break;
        }
        return _out;
    }

    private void ExpandContainer(string container)
    {
        if (!TryAttributes(container, out var attrs)) return;
        bool isReparse = IsReparse(attrs);
        bool isDir = (attrs & FileAttributes.Directory) != 0;

        switch (_rule.Match.Kind)
        {
            case MatchKind.Self:
                if (isReparse) return; // never emit a symlink / junction itself
                Offer(container, isDir);
                break;
            case MatchKind.Children:
                if (!isDir || isReparse) return;
                Children(container, level: 1);
                break;
            case MatchKind.Find:
                if (!isDir || isReparse) return;
                Find(container, level: 1);
                break;
        }
    }

    // MARK: children

    private void Children(string dir, int level)
    {
        if (_capped) return;
        bool showHidden = _rule.Match.IncludeHidden || StartsWithDot(_rule.Match.Glob);
        foreach (var entry in ListSorted(dir))
        {
            _ct.ThrowIfCancellationRequested();
            if (_capped) return;
            if (StartsWithDot(entry.Name) && !showHidden) continue;
            if (!TryAttributes(entry.FullName, out var a)) continue;
            bool isDir = (a & FileAttributes.Directory) != 0;

            if (level < _rule.Match.Depth)
            {
                if (!isDir || IsReparse(a)) continue; // never follow a reparse point through intermediate levels
                Children(entry.FullName, level + 1);
                continue;
            }

            if (IsReparse(a)) continue;
            if (!GlobMatches(_rule.Match.Glob, entry.Name)) continue;
            if (IsExcluded(entry.Name)) continue;
            if (!TypeMatches(_rule.Match.Type, isDir)) continue;
            Offer(entry.FullName, isDir);
        }
    }

    // MARK: find

    private void Find(string dir, int level)
    {
        if (_capped) return;
        int maxDepth = Math.Max(1, _rule.Match.MaxDepth);
        foreach (var entry in ListSorted(dir))
        {
            _ct.ThrowIfCancellationRequested();
            if (_capped) return;
            if (!TryAttributes(entry.FullName, out var a)) continue;
            if (IsReparse(a)) continue;
            bool isDir = (a & FileAttributes.Directory) != 0;
            if (IsExcluded(entry.Name)) continue;

            bool hit = _rule.Match.Name is { } namePat
                && GlobMatches(namePat, entry.Name)
                && TypeMatches(_rule.Match.Type, isDir)
                && _rule.Match.Marker is { } marker
                && Exists(JoinChild(dir, marker));
            if (hit)
            {
                Offer(entry.FullName, isDir);
                if (_rule.Match.Prune) continue;
            }

            if (!isDir || level >= maxDepth) continue;
            if (IsSkippedName(entry.Name)) continue;
            var verdict = _guard.Check(entry.FullName);
            if (!verdict.IsAllowed && verdict.Denial!.Reason.IsHard()) continue;
            Find(entry.FullName, level + 1);
        }
    }

    // MARK: shared

    private void Offer(string path, bool isDir)
    {
        if (_capped) return;
        if (!_guard.Check(path).IsAllowed) { GuardDropped++; return; }
        if (_out.Count >= _cap) { _capped = true; return; }
        _out.Add(new RuleCandidate(WindowsPath.Lexical(path), WindowsPath.Lexical(_rule.Paths[0]), isDir));
    }

    private static bool TypeMatches(string type, bool isDir) => type switch
    {
        "directory" => isDir,
        "file" => !isDir,
        _ => true, // "any" (reparse points are already excluded by callers)
    };

    private bool IsExcluded(string name)
    {
        foreach (var pat in _rule.Match.Exclude)
            if (GlobMatches(pat, name)) return true;
        return false;
    }

    private static bool GlobMatches(string pattern, string name)
        => GlobMatcher.Matches(WindowsPath.Fold(pattern), WindowsPath.Fold(name));

    private static bool StartsWithDot(string? s) => s is { Length: > 0 } && s[0] == '.';

    private static bool IsReparse(FileAttributes a) => (a & FileAttributes.ReparsePoint) != 0;

    private static bool IsSkippedName(string name)
    {
        var folded = WindowsPath.Fold(name);
        return folded == ".git" || folded == "node_modules";
    }

    private static bool TryAttributes(string path, out FileAttributes attrs)
    {
        try { attrs = File.GetAttributes(path); return true; }
        catch { attrs = default; return false; }
    }

    private static bool Exists(string p)
    {
        try { return File.Exists(p) || Directory.Exists(p); }
        catch { return false; }
    }

    private static string JoinChild(string dir, string child) => dir.TrimEnd('\\', '/') + "\\" + child;

    /// <summary>Entries of <paramref name="dir"/> sorted by name (ordinal) for a deterministic order; empty on any read error.</summary>
    private static IEnumerable<FileSystemInfo> ListSorted(string dir)
    {
        FileSystemInfo[] infos;
        try
        {
            infos = new DirectoryInfo(dir).GetFileSystemInfos();
        }
        catch
        {
            return Array.Empty<FileSystemInfo>();
        }
        Array.Sort(infos, (x, y) => string.CompareOrdinal(x.Name, y.Name));
        return infos;
    }
}
