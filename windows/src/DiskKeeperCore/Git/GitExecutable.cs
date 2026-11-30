namespace DiskKeeperCore.Git;

/// <summary>
/// Finds the <c>git</c> executable without trusting a wide <c>PATH</c> (PLAN §2.4, invariant 19). It prefers
/// the well-known Git for Windows install locations and a <c>GIT_EXE</c> override, and only falls back to the
/// bare name <c>git</c> (resolved by the OS loader) when nothing else is found — which is what the CI runner
/// and non-Windows test hosts use.
/// </summary>
public static class GitExecutable
{
    /// <summary>Returns an absolute git path when one of the known locations exists, else <c>null</c>.</summary>
    public static string? LocateAbsolute()
    {
        var overridePath = Environment.GetEnvironmentVariable("GIT_EXE");
        if (!string.IsNullOrEmpty(overridePath) && File.Exists(overridePath)) return overridePath;

        foreach (var candidate in KnownWindowsPaths())
        {
            try { if (File.Exists(candidate)) return candidate; }
            catch { /* unreadable: skip */ }
        }
        return null;
    }

    /// <summary>
    /// The executable to hand the process runner: an absolute path when found, otherwise the bare name
    /// <c>git</c> so the OS loader finds it on the CI runner / non-Windows test host.
    /// </summary>
    public static string Resolve() => LocateAbsolute() ?? "git";

    private static IEnumerable<string> KnownWindowsPaths()
    {
        if (!OperatingSystem.IsWindows()) yield break;

        string programFiles = Environment.GetEnvironmentVariable("ProgramFiles") ?? @"C:\Program Files";
        string programFilesX86 = Environment.GetEnvironmentVariable("ProgramFiles(x86)") ?? @"C:\Program Files (x86)";
        string localAppData = Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? "";

        yield return Path.Combine(programFiles, "Git", "cmd", "git.exe");
        yield return Path.Combine(programFilesX86, "Git", "cmd", "git.exe");
        if (!string.IsNullOrEmpty(localAppData))
            yield return Path.Combine(localAppData, "Programs", "Git", "cmd", "git.exe");
    }
}
