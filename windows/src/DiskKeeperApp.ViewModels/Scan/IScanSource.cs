using DiskKeeperCore.Scan;

namespace DiskKeeperApp.ViewModels.Scan;

/// <summary>
/// A source of scan events for the view-model. The real app wraps <see cref="ScanEngine"/>; tests supply a
/// scripted sequence. This indirection keeps the view-model testable without touching the filesystem.
/// </summary>
public interface IScanSource
{
    IAsyncEnumerable<ScanEvent> ScanAsync(CancellationToken ct = default);
}
