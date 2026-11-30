using DiskKeeperCore.Scan;

namespace DiskKeeperApp.ViewModels.Scan;

/// <summary>Adapts the read-only <see cref="ScanEngine"/> to <see cref="IScanSource"/>.</summary>
public sealed class ScanEngineSource : IScanSource
{
    private readonly ScanEngine _engine;

    public ScanEngineSource(ScanEngine engine) => _engine = engine ?? throw new ArgumentNullException(nameof(engine));

    public IAsyncEnumerable<ScanEvent> ScanAsync(CancellationToken ct = default) => _engine.ScanAsync(ct);
}
