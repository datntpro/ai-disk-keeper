using DiskKeeperCore.Model;

namespace DiskKeeperCore.Scan;

/// <summary>
/// A source of scan items. Implementations MUST be read-only: no writes, no renames, no git commands that
/// take locks, no network, no reading of file content. They report items through the
/// <see cref="IScanSink"/>; the engine re-checks every item with the guard and drops overlaps, so a scanner
/// never needs to coordinate with other scanners. Port of the macOS <c>Scanner</c> protocol.
/// </summary>
public interface IScanner
{
    /// <summary>Stable id, e.g. "rules". Used in warnings and progress.</summary>
    string Id { get; }

    /// <summary>
    /// The virtual namespace this scanner owns (folded key form, e.g. "docker"), or null when it reports
    /// only real files. Only the owning scanner may report virtual items in its namespace; the engine drops
    /// a virtual item whose namespace does not match its scanner. Port of the macOS <c>virtualNamespace</c>.
    /// </summary>
    string? VirtualNamespace => null;

    /// <summary>
    /// Runs to completion or throws. <see cref="OperationCanceledException"/> must propagate. Any other
    /// exception becomes one <see cref="ScanWarning.Kind.ScannerFailed"/> warning; items already emitted stay.
    /// </summary>
    Task ScanAsync(ScanContext context, IScanSink sink, CancellationToken ct);
}

/// <summary>Absolute (not delta) progress of one scanner.</summary>
public readonly record struct ScannerProgress(
    int CandidatesFound = 0,
    int CandidatesSized = 0,
    long BytesFound = 0,
    int GuardDropped = 0);

/// <summary>Callbacks into the engine (or a test collector). Thread-safe: a scanner may call these from parallel tasks.</summary>
public interface IScanSink
{
    ValueTask ItemAsync(ScanItem item, CancellationToken ct);
    ValueTask WarningAsync(ScanWarning warning, CancellationToken ct);
    ValueTask ProgressAsync(ScannerProgress progress, CancellationToken ct);
}
