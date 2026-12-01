using DiskKeeperApp.ViewModels.Cleanup;
using DiskKeeperCore.Cleanup;

namespace DiskKeeperApp;

/// <summary>
/// Builds the real cleanup seam for the running app: a live <see cref="CleanupEngine"/> (real protected-path
/// guard, Recycle Bin, Restart Manager, Win32 probes) wrapped as an <see cref="ICleanupSource"/>, reading its
/// audit log from <c>%LOCALAPPDATA%\AIDiskKeeper\audit.jsonl</c>. The engine is the only code that mutates the
/// disk; this just hands the view-model a seam onto it, so nothing here deletes or bypasses a gate.
/// </summary>
public static class RealCleanup
{
    public static ICleanupSource CreateSource()
    {
        var env = RealScan.BuildEnvironment();
        var engine = CleanupEngine.CreateWithRuleProtects(env, DiskKeeperCore.Rules.RuleLoader.BundledRulesDirectory);
        string auditPath = AuditLog.DefaultPath(env);
        return new CleanupEngineSource(engine, auditPath);
    }
}
