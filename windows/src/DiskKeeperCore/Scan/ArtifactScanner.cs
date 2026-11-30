using DiskKeeperCore.FS;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Finds regenerable build-artifact directories (<c>node_modules</c>, <c>.venv</c>, <c>target</c>,
/// <c>bin</c>, <c>obj</c>, <c>.next</c>, <c>dist</c>) under the configured roots and attributes each to the
/// project that owns it. Read-only: it only lists directories and sizes the artifact tree. An artifact is
/// reported only when it sits inside a project (a directory with a build marker such as
/// <c>package.json</c>, <c>Cargo.toml</c>, <c>*.csproj</c> or <c>.git</c>), which keeps stray
/// <c>bin</c>/<c>dist</c> folders out. Build artifacts are regenerable, so they are tier
/// <see cref="RiskTier.Safe"/>; v3 attaches no cleanup path (<see cref="CleanupMethod.None"/>). Port of the
/// macOS build-artifact scanning, Windows paths.
/// </summary>
public sealed class ArtifactScanner : IScanner
{
    public string Id => "artifacts";

    private readonly IReadOnlyList<string> _searchRoots;
    private readonly int _maxDepth;

    private const int MaxItems = 50_000;

    private static readonly Dictionary<string, ToolId> ArtifactTools = new(StringComparer.OrdinalIgnoreCase)
    {
        ["node_modules"] = new ToolId("node"),
        [".next"] = new ToolId("node"),
        ["dist"] = new ToolId("node"),
        [".venv"] = new ToolId("python"),
        ["venv"] = new ToolId("python"),
        ["target"] = new ToolId("rust"),
        ["bin"] = new ToolId("dotnet"),
        ["obj"] = new ToolId("dotnet"),
    };

    private static readonly HashSet<string> MarkerFiles = new(StringComparer.OrdinalIgnoreCase)
    {
        "package.json", "Cargo.toml", "pyproject.toml", "requirements.txt", "setup.py",
        "go.mod", "pom.xml", "build.gradle", "build.gradle.kts",
    };

    private static readonly HashSet<string> MarkerExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".sln", ".csproj", ".fsproj", ".vbproj",
    };

    private static readonly HashSet<string> SkippedNames = new(StringComparer.OrdinalIgnoreCase)
    {
        ".git", "Windows", "Program Files", "Program Files (x86)", "$Recycle.Bin",
    };

    public ArtifactScanner(IReadOnlyList<string> searchRoots, int maxDepth = 8)
    {
        _searchRoots = searchRoots;
        _maxDepth = Math.Max(1, maxDepth);
    }

    private readonly record struct Frame(string Dir, int Depth, string? ProjectPath, string? ProjectName);

    public async Task ScanAsync(ScanContext context, IScanSink sink, CancellationToken ct)
    {
        int found = 0, sized = 0, guardDropped = 0;
        long bytes = 0;

        var stack = new Stack<Frame>();
        foreach (var root in _searchRoots)
        {
            try { if (Directory.Exists(root)) stack.Push(new Frame(WindowsPath.Lexical(root), 0, null, null)); }
            catch { /* unreadable root */ }
        }

        while (stack.Count > 0)
        {
            ct.ThrowIfCancellationRequested();
            var frame = stack.Pop();
            if (found >= MaxItems) break;

            string[] childDirs;
            try { childDirs = Directory.GetDirectories(frame.Dir); }
            catch { continue; }
            Array.Sort(childDirs, StringComparer.Ordinal);

            // This directory becomes the owning project when it carries a build marker.
            string? projectPath = frame.ProjectPath;
            string? projectName = frame.ProjectName;
            if (HasMarker(frame.Dir))
            {
                projectPath = frame.Dir;
                var comps = WindowsPath.Components(frame.Dir);
                projectName = comps.Count == 0 ? frame.Dir : comps[^1];
            }

            foreach (var child in childDirs)
            {
                ct.ThrowIfCancellationRequested();
                string name = Path.GetFileName(child);
                if (IsReparsePoint(child)) continue;

                if (ArtifactTools.TryGetValue(name, out var tool))
                {
                    if (projectPath is null) continue; // stray artifact, no owning project: skip (and do not descend)
                    string path = WindowsPath.Lexical(child);
                    if (!context.Guard.Check(path).IsAllowed) { guardDropped++; continue; }

                    SizeReport report;
                    try { report = context.Sizer.Size(path, ct); }
                    catch (FileSizerException) { continue; }

                    var item = BuildItem(path, name, tool, projectPath, projectName!, report);
                    found++;
                    sized++;
                    bytes += report.AllocatedBytes;
                    await sink.ItemAsync(item, ct);
                    continue; // never descend into an artifact directory
                }

                if (SkippedNames.Contains(name)) continue;
                if (frame.Depth + 1 <= _maxDepth)
                    stack.Push(new Frame(child, frame.Depth + 1, projectPath, projectName));
            }

            await sink.ProgressAsync(
                new ScannerProgress(CandidatesFound: found, CandidatesSized: sized, BytesFound: bytes, GuardDropped: guardDropped), ct);
        }

        await sink.ProgressAsync(
            new ScannerProgress(CandidatesFound: found, CandidatesSized: sized, BytesFound: bytes, GuardDropped: guardDropped), ct);
    }

    private static ScanItem BuildItem(string path, string name, ToolId tool, string projectPath, string projectName, SizeReport report)
    {
        var project = new ProjectRef(WindowsPath.Lexical(projectPath), projectName);
        string ruleId = "artifact." + name.TrimStart('.');
        return ScanItem.Create(
            path: path,
            displayName: name,
            tool: tool,
            category: ItemCategory.BuildArtifact,
            sizeAllocated: report.AllocatedBytes,
            sizeLogical: report.LogicalBytes,
            fileCount: report.FileCount,
            lastModified: report.NewestModification,
            tier: RiskTier.Safe,
            explanation: $"Regenerable {name} build artifact in {projectName}.",
            ruleId: ruleId,
            project: project,
            cleanup: CleanupMethod.None,
            flags: report.Flags);
    }

    private static bool HasMarker(string dir)
    {
        try
        {
            if (Directory.Exists(Path.Combine(dir, ".git")) || File.Exists(Path.Combine(dir, ".git")))
                return true;
            foreach (var file in Directory.EnumerateFiles(dir))
            {
                string fileName = Path.GetFileName(file);
                if (MarkerFiles.Contains(fileName)) return true;
                if (MarkerExtensions.Contains(Path.GetExtension(fileName))) return true;
            }
        }
        catch { /* unreadable: not a project root */ }
        return false;
    }

    private static bool IsReparsePoint(string dir)
    {
        try { return (File.GetAttributes(dir) & FileAttributes.ReparsePoint) != 0; }
        catch { return false; }
    }
}
