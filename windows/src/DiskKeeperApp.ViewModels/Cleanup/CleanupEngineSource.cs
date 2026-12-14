using DiskKeeperCore.Cleanup;
using DiskKeeperCore.Model;

namespace DiskKeeperApp.ViewModels.Cleanup;

/// <summary>
/// Adapts a live <see cref="CleanupEngine"/> and its audit file to <see cref="ICleanupSource"/>. The single
/// engine instance is shared across <see cref="Plan"/> and <see cref="Execute"/> so plan binding works (the
/// engine remembers the plan it issued).
/// </summary>
public sealed class CleanupEngineSource : ICleanupSource
{
    private readonly CleanupEngine _engine;
    private readonly string _auditPath;

    public CleanupEngineSource(CleanupEngine engine, string auditPath)
    {
        _engine = engine ?? throw new ArgumentNullException(nameof(engine));
        _auditPath = auditPath ?? throw new ArgumentNullException(nameof(auditPath));
    }

    public CleanupPlan Plan(IReadOnlyList<ScanItem> items, SelectionMode mode, CancellationToken ct = default,
        IReadOnlySet<string>? bulkIds = null)
        => _engine.Plan(items, mode, ct, bulkIds);

    public CleanupReport Execute(CleanupPlan plan, Action<CleanupProgress>? progress = null, CancellationToken ct = default)
        => _engine.Execute(plan, progress, ct);

    public IReadOnlyList<AuditRecord> ReadHistory()
    {
        if (!File.Exists(_auditPath)) return Array.Empty<AuditRecord>();
        // Newest first: the log is append-only (chronological), so reverse it for display.
        return AuditLog.Read(_auditPath).Reverse().ToList();
    }
}
