using DiskKeeperCore.Model;

namespace DiskKeeperCore.Scan;

/// <summary>Aggregate progress of one scan, summed over every scanner's latest <see cref="ScannerProgress"/>.</summary>
public readonly record struct ScanProgress(
    int ScannersFinished = 0,
    int ScannersTotal = 0,
    int CandidatesFound = 0,
    int CandidatesSized = 0,
    int ItemsFound = 0,
    long BytesFound = 0);

/// <summary>
/// One event of a scan. Contract: <see cref="ScanStarted"/> first (once); exactly one terminal event
/// (<see cref="ScanFinished"/> or <see cref="ScanCancelled"/>) last, after which the stream ends. Every
/// <see cref="ScanItemFound"/> item passed the guard and overlaps no other item. Port of the macOS
/// <c>ScanEvent</c>.
/// </summary>
public abstract record ScanEvent;

public sealed record ScanStarted(Guid Id, DateTimeOffset StartedAt, IReadOnlyList<string> ScannerIds) : ScanEvent;

public sealed record ScanItemFound(ScanItem Item) : ScanEvent;

/// <summary>
/// Emitted once per adjuster that ran, after all scanners finished, carrying the full item list as it
/// stands after that adjuster. The terminal result already holds the final, adjusted items. Port of the
/// macOS <c>itemsAdjusted</c> event.
/// </summary>
public sealed record ScanItemsAdjusted(IReadOnlyList<ScanItem> Items) : ScanEvent;

public sealed record ScanProgressed(ScanProgress Progress) : ScanEvent;

public sealed record ScanWarned(ScanWarning Warning) : ScanEvent;

/// <summary><c>WasCancelled == false</c>.</summary>
public sealed record ScanFinished(ScanResult Result) : ScanEvent;

/// <summary>Partial result; <c>WasCancelled == true</c>, <c>FinishedAt</c> set.</summary>
public sealed record ScanCancelled(ScanResult Result) : ScanEvent;
