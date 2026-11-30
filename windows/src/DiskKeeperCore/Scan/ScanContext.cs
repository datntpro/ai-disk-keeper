using DiskKeeperCore.FS;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Shared, read-only context handed to every scanner: the Windows environment, the protected-path guard,
/// the clock (<see cref="Now"/>, fixed for the whole scan so tiers are reproducible), the sizer and the
/// sizing concurrency. Port of the macOS <c>ScanContext</c>, trimmed to the read-only scan.
/// </summary>
public sealed class ScanContext
{
    public WindowsEnvironment Environment { get; }
    public ProtectedPaths Guard { get; }
    public DateTimeOffset Now { get; }
    public FileSizer Sizer { get; }
    /// <summary>How many candidates one scanner sizes at once. Clamped to at least 1.</summary>
    public int MaxConcurrentSizing { get; }

    public static int DefaultConcurrentSizing => Math.Max(2, Math.Min(8, System.Environment.ProcessorCount));

    public ScanContext(
        WindowsEnvironment environment,
        ProtectedPaths guard,
        DateTimeOffset? now = null,
        FileSizer? sizer = null,
        int? maxConcurrentSizing = null)
    {
        Environment = environment;
        Guard = guard;
        Now = now ?? DateTimeOffset.Now;
        Sizer = sizer ?? new FileSizer();
        MaxConcurrentSizing = Math.Max(1, maxConcurrentSizing ?? DefaultConcurrentSizing);
    }
}
