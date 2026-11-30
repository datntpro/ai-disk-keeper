using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Where Docker Desktop keeps its data on Windows and how to reach its CLI. Docker Desktop on Windows runs
/// its engine in a WSL2 VM whose storage is one or more <c>.vhdx</c> files under
/// <c>%LOCALAPPDATA%\Docker</c>; the CLI is <c>docker.exe</c> under Program Files and the engine listens on
/// the named pipe <c>\\.\pipe\docker_engine</c>. OrbStack and Colima do not exist on Windows and are not
/// detected (PLAN §2.3, §6.4). Injected into the scanner so tests pin exact values. Port of the macOS
/// <c>DockerRuntimeLayout</c>, narrowed to Docker Desktop / WSL2.
/// </summary>
public sealed class DockerWindowsLayout
{
    /// <summary>Absolute <c>.vhdx</c> paths to stat for size (report only; never opened or compacted).</summary>
    public IReadOnlyList<string> DiskImageCandidates { get; }

    /// <summary>Absolute <c>docker.exe</c> path, or null when the CLI is not installed.</summary>
    public string? CliExecutable { get; }

    /// <summary>True when the engine named pipe is present (the CLI can answer read-only queries).</summary>
    public bool EnginePipeAvailable { get; }

    public DockerWindowsLayout(IReadOnlyList<string> diskImageCandidates, string? cliExecutable, bool enginePipeAvailable)
    {
        DiskImageCandidates = diskImageCandidates;
        CliExecutable = cliExecutable;
        EnginePipeAvailable = enginePipeAvailable;
    }

    private const string EnginePipe = @"\\.\pipe\docker_engine";

    public static DockerWindowsLayout Detect(ScanContext context)
    {
        var disks = FindDiskImages(context.Environment.LocalAppData);
        var cli = FindCli();
        bool pipe = cli is not null && EnginePipePresent();
        return new DockerWindowsLayout(disks, cli, pipe);
    }

    private static IReadOnlyList<string> FindDiskImages(string localAppData)
    {
        string dockerDir = Path.Combine(localAppData, "Docker");
        if (!SafeDirectoryExists(dockerDir)) return Array.Empty<string>();
        try
        {
            var options = new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true };
            return Directory.EnumerateFiles(dockerDir, "*.vhdx", options).ToList();
        }
        catch
        {
            return Array.Empty<string>();
        }
    }

    private static string? FindCli()
    {
        string? overridePath = Environment.GetEnvironmentVariable("DOCKER_EXE");
        if (!string.IsNullOrEmpty(overridePath) && SafeFileExists(overridePath)) return overridePath;

        if (!OperatingSystem.IsWindows()) return null;
        string programFiles = Environment.GetEnvironmentVariable("ProgramFiles") ?? @"C:\Program Files";
        foreach (var candidate in new[]
                 {
                     Path.Combine(programFiles, "Docker", "Docker", "resources", "bin", "docker.exe"),
                     Path.Combine(programFiles, "Docker", "Docker", "resources", "docker.exe"),
                 })
        {
            if (SafeFileExists(candidate)) return candidate;
        }
        return null;
    }

    private static bool EnginePipePresent()
    {
        if (!OperatingSystem.IsWindows()) return false;
        try
        {
            return Directory.EnumerateFiles(@"\\.\pipe\")
                .Any(p => string.Equals(Path.GetFileName(p), "docker_engine", StringComparison.OrdinalIgnoreCase));
        }
        catch
        {
            // Some hosts refuse to enumerate the pipe namespace; fall back to a direct existence check.
            try { return File.Exists(EnginePipe); } catch { return false; }
        }
    }

    private static bool SafeDirectoryExists(string path) { try { return Directory.Exists(path); } catch { return false; } }
    private static bool SafeFileExists(string path) { try { return File.Exists(path); } catch { return false; } }
}
