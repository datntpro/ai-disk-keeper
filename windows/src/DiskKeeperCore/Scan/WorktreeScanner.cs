using DiskKeeperCore.FS;
using DiskKeeperCore.Git;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Finds git worktrees under the configured roots and classifies each LINKED worktree by its git state
/// (<see cref="WorktreeClassifier"/>). Read-only: it lists directories, reads the <c>.git</c> marker, and
/// runs git reporting commands only (invariants 1, 4). The main checkout and bare repositories are context,
/// never emitted. A linked worktree is Safe only when the full Safe gate passes: git proves it merged + clean
/// + stash-free + fully pushed + no precious ignored file, no process holds it, this app is not running in it,
/// and it has been idle for the threshold (<see cref="WorktreeClassifier"/>). Everything else is Review with a
/// reason. No cleanup path is attached (v5a is still report-only), so every item carries
/// <see cref="CleanupMethod.None"/>. Port of the macOS worktree inventory.
/// </summary>
public sealed class WorktreeScanner : IScanner
{
    public string Id => "worktrees";

    private readonly IReadOnlyList<string> _searchRoots;
    private readonly GitInspector _git;
    private readonly IInUseProbe _inUseProbe;
    private readonly TimeSpan _idleThreshold;
    private readonly int _maxDepth;

    private const int MaxRepos = 5_000;

    private static readonly HashSet<string> SkippedNames = new(StringComparer.OrdinalIgnoreCase)
    {
        ".git", "node_modules", ".venv", "venv", "target", "bin", "obj", ".next", "dist",
        "Windows", "Program Files", "Program Files (x86)", "$Recycle.Bin",
    };

    public WorktreeScanner(
        IReadOnlyList<string> searchRoots,
        GitInspector? git = null,
        int maxDepth = 4,
        IInUseProbe? inUseProbe = null,
        TimeSpan? idleThreshold = null)
    {
        _searchRoots = searchRoots;
        _git = git ?? new GitInspector();
        _inUseProbe = inUseProbe ?? RestartManagerInUseProbe.Instance;
        _idleThreshold = idleThreshold ?? WorktreeClassifier.DefaultIdleThreshold;
        _maxDepth = Math.Max(1, maxDepth);
    }

    public async Task ScanAsync(ScanContext context, IScanSink sink, CancellationToken ct)
    {
        var seenRepos = new HashSet<string>(StringComparer.Ordinal);
        int found = 0, sized = 0, guardDropped = 0;
        long bytes = 0;

        foreach (var probeDir in DiscoverRepoDirs(ct))
        {
            ct.ThrowIfCancellationRequested();
            var entries = _git.ListWorktrees(probeDir, ct);
            if (entries.Count == 0) continue;

            // Dedupe by the main working tree (first entry): several probe dirs map to one repository.
            var mainKey = string.Join("\\", WindowsPath.KeyComponents(entries[0].Path));
            if (!seenRepos.Add(mainKey)) continue;
            if (seenRepos.Count > MaxRepos) break;

            foreach (var entry in entries)
            {
                ct.ThrowIfCancellationRequested();
                if (entry.IsMain || entry.IsBare) continue;
                if (!WindowsPath.IsAbsolute(entry.Path)) continue;

                string path = WindowsPath.Lexical(entry.Path);
                if (!Directory.Exists(path)) continue; // orphan / prunable: nothing on disk to report
                if (!context.Guard.Check(path).IsAllowed) { guardDropped++; continue; }

                var git = _git.Inspect(path, ct);

                SizeReport report;
                try { report = context.Sizer.Size(path, ct); }
                catch (FileSizerException) { report = SizeReport.Empty; }

                var runtime = BuildRuntime(path, report, context.Now, ct);
                var verdict = WorktreeClassifier.Classify(git, runtime);

                var item = BuildItem(path, entries[0].Path, git, verdict, report);
                found++;
                sized++;
                bytes += report.AllocatedBytes;
                await sink.ItemAsync(item, ct);
            }

            await sink.ProgressAsync(
                new ScannerProgress(CandidatesFound: found, CandidatesSized: sized, BytesFound: bytes, GuardDropped: guardDropped), ct);
        }

        await sink.ProgressAsync(
            new ScannerProgress(CandidatesFound: found, CandidatesSized: sized, BytesFound: bytes, GuardDropped: guardDropped), ct);
    }

    private static ScanItem BuildItem(string path, string repoPath, GitState git, WorktreeVerdict verdict, SizeReport report)
    {
        string repoLexical = WindowsPath.Lexical(repoPath);
        var repoComps = WindowsPath.Components(repoLexical);
        string repoName = repoComps.Count == 0 ? repoLexical : repoComps[^1];
        var project = new ProjectRef(repoLexical, repoName);

        var comps = WindowsPath.Components(path);
        string name = comps.Count == 0 ? path : comps[^1];
        string branchSuffix = git.BranchName is { Length: > 0 } b ? $" ({b})" : "";

        return ScanItem.Create(
            path: path,
            displayName: name + branchSuffix,
            tool: ToolId.Git,
            category: ItemCategory.Worktree,
            sizeAllocated: report.AllocatedBytes,
            sizeLogical: report.LogicalBytes,
            fileCount: report.FileCount,
            lastModified: report.NewestModification,
            tier: verdict.Tier,
            explanation: verdict.Explanation,
            ruleId: "worktree.git",
            project: project,
            cleanup: CleanupMethod.None,
            flags: report.Flags);
    }

    /// <summary>Gathers the live (non-git) Safe-gate facts: who holds the tree, whether this app runs in it, and idle time.</summary>
    private WorktreeRuntime BuildRuntime(string path, SizeReport report, DateTimeOffset now, CancellationToken ct)
    {
        IReadOnlyList<ProcessHold>? holders = null;
        var snapshot = _inUseProbe.Probe(new[] { path }, ct);
        if (snapshot.Readable)
            holders = snapshot.Holders.TryGetValue(path, out var holder)
                ? new[] { holder }
                : Array.Empty<ProcessHold>();

        return new WorktreeRuntime
        {
            Holders = holders,
            ContainsOwnWorkingDir = ContainsOwnCwd(path),
            LastActivity = report.NewestModification,
            Now = now,
            IdleThreshold = _idleThreshold,
        };
    }

    /// <summary>True when this process's working directory is the worktree or lies inside it.</summary>
    private static bool ContainsOwnCwd(string worktreePath)
    {
        string cwd;
        try { cwd = Environment.CurrentDirectory; }
        catch { return false; }
        if (!WindowsPath.IsAbsolute(cwd)) return false;

        var wtKey = WindowsPath.KeyComponents(worktreePath);
        var cwdKey = WindowsPath.KeyComponents(cwd);
        if (cwdKey.Count < wtKey.Count) return false;
        for (int i = 0; i < wtKey.Count; i++)
            if (!string.Equals(wtKey[i], cwdKey[i], StringComparison.Ordinal)) return false;
        return true;
    }

    // MARK: discovery

    /// <summary>Directories under the roots that hold a <c>.git</c> marker. Descent stops at a repo and at skipped names.</summary>
    private IEnumerable<string> DiscoverRepoDirs(CancellationToken ct)
    {
        var stack = new Stack<(string Dir, int Depth)>();
        foreach (var root in _searchRoots)
        {
            try { if (Directory.Exists(root)) stack.Push((WindowsPath.Lexical(root), 0)); }
            catch { /* unreadable root */ }
        }

        while (stack.Count > 0)
        {
            ct.ThrowIfCancellationRequested();
            var (dir, depth) = stack.Pop();

            if (HasGitMarker(dir)) { yield return dir; continue; }
            if (depth >= _maxDepth) continue;

            string[] children;
            try { children = Directory.GetDirectories(dir); }
            catch { continue; }
            Array.Sort(children, StringComparer.Ordinal);

            foreach (var child in children)
            {
                string name = Path.GetFileName(child);
                if (SkippedNames.Contains(name)) continue;
                if (IsReparsePoint(child)) continue;
                stack.Push((child, depth + 1));
            }
        }
    }

    private static bool HasGitMarker(string dir)
    {
        try
        {
            string git = Path.Combine(dir, ".git");
            return Directory.Exists(git) || File.Exists(git);
        }
        catch { return false; }
    }

    private static bool IsReparsePoint(string dir)
    {
        try { return (File.GetAttributes(dir) & FileAttributes.ReparsePoint) != 0; }
        catch { return false; }
    }
}
