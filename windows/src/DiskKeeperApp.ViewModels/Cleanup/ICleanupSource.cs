using DiskKeeperCore.Cleanup;
using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels.Cleanup;

/// <summary>
/// The view-model's seam onto <see cref="CleanupEngine"/> and the audit log. The real app wraps a live
/// engine (<see cref="CleanupEngineSource"/>); tests supply a fake. This keeps the cleanup view-models
/// testable without the Recycle Bin or a real filesystem.
/// </summary>
public interface ICleanupSource
{
    /// <summary>Dry run. Never mutates anything. See <see cref="CleanupEngine.Plan"/>.</summary>
    CleanupPlan Plan(IReadOnlyList<ScanItem> items, SelectionMode mode, CancellationToken ct = default,
        IReadOnlySet<string>? bulkIds = null);

    /// <summary>Executes an issued plan exactly once. See <see cref="CleanupEngine.Execute"/>.</summary>
    CleanupReport Execute(CleanupPlan plan, Action<CleanupProgress>? progress = null, CancellationToken ct = default);

    /// <summary>Reads the audit log newest-first; an empty list when there is nothing yet.</summary>
    IReadOnlyList<AuditRecord> ReadHistory();
}
