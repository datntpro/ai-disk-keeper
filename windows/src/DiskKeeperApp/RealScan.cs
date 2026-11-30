using DiskKeeperCore.Rules;
using DiskKeeperCore.Safety;
using DiskKeeperCore.Scan;

namespace DiskKeeperApp;

/// <summary>
/// Builds the real, read-only <see cref="ScanEngine"/> for the running app: the same scanner set the
/// <c>adk-scan</c> CLI uses (rules + worktree + artifact + model-weights + Docker, with the in-use
/// adjuster). Nothing here deletes, moves or opens file content.
/// </summary>
public static class RealScan
{
    public static ScanEngine CreateEngine()
    {
        string userProfile = Environment.GetEnvironmentVariable("USERPROFILE")
            ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string temp = Path.GetTempPath();

        var variables = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (System.Collections.DictionaryEntry e in Environment.GetEnvironmentVariables())
            if (e.Key is string k && e.Value is string v) variables[k] = v;

        var env = WindowsEnvironment.FromProfile(userProfile, temp, variables);
        var roots = new[] { userProfile };
        var extraScanners = new List<IScanner>
        {
            new WorktreeScanner(roots),
            new ArtifactScanner(roots),
            new ModelWeightsScanner(),
            new DockerScanner(),
        };
        var adjusters = new List<IItemAdjuster>
        {
            new InUseAdjuster(RestartManagerInUseProbe.Instance),
        };
        // The live scan resolves junctions/reparse points to their real path before the guard checks them
        // (issue #174); the real %USERPROFILE% roots are long-form, so normalisation never fights the roots.
        return ScanEngine.CreateDefault(env, RuleLoader.BundledRulesDirectory,
            extraScanners: extraScanners, adjusters: adjusters, resolver: Win32PathResolver.Instance);
    }
}
