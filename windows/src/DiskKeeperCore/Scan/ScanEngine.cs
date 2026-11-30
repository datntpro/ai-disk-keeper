using System.Runtime.CompilerServices;
using System.Threading.Channels;
using DiskKeeperCore.FS;
using DiskKeeperCore.Model;
using DiskKeeperCore.Rules;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Runs scanners concurrently and turns what they report into one ordered, cancellable event stream.
/// The engine re-checks every item with the guard and drops overlaps (first item to arrive wins), so a
/// scanner never coordinates with another. Read-only throughout. Port of the macOS <c>ScanEngine</c>,
/// re-expressed with <see cref="System.Threading.Channels"/> and <see cref="IAsyncEnumerable{T}"/>.
/// </summary>
public sealed class ScanEngine
{
    private readonly ScanContext _context;
    private readonly IReadOnlyList<IScanner> _scanners;
    private readonly IReadOnlyList<ScanWarning> _initialWarnings;
    private readonly IReadOnlyList<IItemAdjuster> _adjusters;

    public ScanEngine(
        ScanContext context,
        IReadOnlyList<IScanner> scanners,
        IReadOnlyList<ScanWarning>? initialWarnings = null,
        IReadOnlyList<IItemAdjuster>? adjusters = null)
    {
        _context = context;
        _scanners = scanners;
        _initialWarnings = initialWarnings ?? Array.Empty<ScanWarning>();
        _adjusters = adjusters ?? Array.Empty<IItemAdjuster>();
    }

    /// <summary>
    /// Loads the rule JSON in <paramref name="rulesDirectory"/>, builds the guard from the rules' protect
    /// patterns, and returns an engine whose only scanner is the <see cref="RuleScanner"/> (plus any
    /// <paramref name="extraScanners"/>). Rule load errors become <see cref="ScanWarning.Kind.RuleError"/>
    /// warnings. Never scans without a guard.
    /// </summary>
    public static ScanEngine CreateDefault(
        WindowsEnvironment environment,
        string rulesDirectory,
        DateTimeOffset? now = null,
        FileSizer? sizer = null,
        IReadOnlyList<IScanner>? extraScanners = null,
        int? maxConcurrentSizing = null,
        IReadOnlyList<IItemAdjuster>? adjusters = null,
        IPathResolver? resolver = null)
    {
        var baseGuard = new ProtectedPaths(environment, resolver: resolver);
        var loaded = new RuleLoader(environment, baseGuard).LoadDirectory(rulesDirectory);
        var guard = new ProtectedPaths(environment, loaded.ProtectPatterns, resolver);
        var context = new ScanContext(environment, guard, now, sizer, maxConcurrentSizing);

        var warnings = new List<ScanWarning>();
        foreach (var e in loaded.Errors)
            warnings.Add(new ScanWarning(ScanWarning.Kind.RuleError, e.ToString(), e.File));
        foreach (var w in loaded.Warnings)
            warnings.Add(new ScanWarning(ScanWarning.Kind.RuleError, w));

        var scanners = new List<IScanner> { new RuleScanner(loaded.Rules) };
        if (extraScanners is not null) scanners.AddRange(extraScanners);
        return new ScanEngine(context, scanners, warnings, adjusters);
    }

    public ScanContext Context => _context;

    /// <summary>
    /// Starts a scan and yields its events: <see cref="ScanStarted"/> once, then items / progress /
    /// warnings, then exactly one terminal <see cref="ScanFinished"/> or <see cref="ScanCancelled"/>.
    /// Cancelling <paramref name="ct"/> ends the scan and yields a <see cref="ScanCancelled"/> with the
    /// partial result.
    /// </summary>
    public async IAsyncEnumerable<ScanEvent> ScanAsync([EnumeratorCancellation] CancellationToken ct = default)
    {
        var startedAt = _context.Now;
        yield return new ScanStarted(Guid.NewGuid(), startedAt, _scanners.Select(s => s.Id).ToList());

        var items = new List<ScanItem>();
        var warnings = new List<ScanWarning>();
        var claims = new PathClaimSet();
        var perScanner = new Dictionary<string, ScannerProgress>(StringComparer.Ordinal);
        long bytesFound = 0;
        int finished = 0;
        int total = _scanners.Count;

        foreach (var w in _initialWarnings)
        {
            warnings.Add(w);
            yield return new ScanWarned(w);
        }

        var channel = Channel.CreateUnbounded<Msg>(new UnboundedChannelOptions { SingleReader = true });
        var runner = Task.Run(async () =>
        {
            try { await Task.WhenAll(_scanners.Select(s => RunScanner(s, channel.Writer, ct))); }
            finally { channel.Writer.TryComplete(); }
        }, CancellationToken.None);

        bool cancelled = false;
        while (true)
        {
            bool hasMore;
            try { hasMore = await channel.Reader.WaitToReadAsync(ct); }
            catch (OperationCanceledException) { cancelled = true; break; }
            if (!hasMore) break;

            while (channel.Reader.TryRead(out var msg))
            {
                switch (msg)
                {
                    case ItemMsg im:
                        if (im.Item.IsVirtual)
                        {
                            // Virtual items (no file behind them) skip the guard, but only from the scanner
                            // that owns the namespace, and only as a tool-command or report-only item.
                            if (!VirtualItemPath.TryParse(im.Item.Path, out var ns)) break;
                            if (!string.Equals(ns, im.Namespace, StringComparison.Ordinal)) break;
                            if (!im.Item.Cleanup.IsToolCommandOrNone) break;
                        }
                        else if (!_context.Guard.Check(im.Item.Path).IsAllowed) break;
                        if (!claims.Claim(im.Item.Path)) break; // overlaps an accepted item: first wins
                        items.Add(im.Item);
                        bytesFound += im.Item.SizeAllocated;
                        yield return new ScanItemFound(im.Item);
                        break;
                    case WarnMsg wm:
                        warnings.Add(wm.Warning);
                        yield return new ScanWarned(wm.Warning);
                        break;
                    case ProgMsg pm:
                        perScanner[pm.ScannerId] = pm.Progress;
                        yield return new ScanProgressed(Snapshot(perScanner, items.Count, bytesFound, finished, total));
                        break;
                    case FinMsg:
                        finished++;
                        yield return new ScanProgressed(Snapshot(perScanner, items.Count, bytesFound, finished, total));
                        break;
                }
            }
        }

        if (ct.IsCancellationRequested) cancelled = true;
        try { await runner; }
        catch (OperationCanceledException) { cancelled = true; }

        // Adjusters run once over the finished list and may only make items more cautious. A non-cancelled
        // scan only; a cancelled one keeps the partial, unadjusted items.
        if (!cancelled)
        {
            foreach (var adjuster in _adjusters)
            {
                if (ct.IsCancellationRequested) { cancelled = true; break; }
                AdjustResult adjusted;
                try { adjusted = await adjuster.AdjustAsync(items, _context, ct); }
                catch (OperationCanceledException) { cancelled = true; break; }
                catch (Exception ex)
                {
                    warnings.Add(new ScanWarning(ScanWarning.Kind.Other, $"{adjuster.Name}: {ex.Message}"));
                    continue;
                }
                if (!AdjusterValidation.IsMonotonic(items, adjusted.Items))
                {
                    warnings.Add(new ScanWarning(ScanWarning.Kind.Other, $"{adjuster.Name}: adjuster output rejected"));
                    continue;
                }
                items = adjusted.Items.ToList();
                foreach (var w in adjusted.Warnings)
                {
                    warnings.Add(w);
                    yield return new ScanWarned(w);
                }
                yield return new ScanItemsAdjusted(items);
            }
        }

        var result = ScanResult.Create(items, startedAt, warnings, DateTimeOffset.Now, cancelled);
        yield return cancelled ? new ScanCancelled(result) : new ScanFinished(result);
    }

    private async Task RunScanner(IScanner scanner, ChannelWriter<Msg> writer, CancellationToken ct)
    {
        var sink = new ChannelSink(writer, scanner.Id, scanner.VirtualNamespace);
        try
        {
            await scanner.ScanAsync(_context, sink, ct);
        }
        catch (OperationCanceledException) { /* cancellation is expected */ }
        catch (Exception ex)
        {
            await writer.WriteAsync(
                new WarnMsg(new ScanWarning(ScanWarning.Kind.ScannerFailed, $"{scanner.Id}: {ex.Message}")),
                CancellationToken.None);
        }
        finally
        {
            await writer.WriteAsync(new FinMsg(scanner.Id), CancellationToken.None);
        }
    }

    private static ScanProgress Snapshot(
        Dictionary<string, ScannerProgress> perScanner, int itemsFound, long bytesFound, int finished, int total)
    {
        int candidatesFound = 0, candidatesSized = 0;
        foreach (var p in perScanner.Values)
        {
            candidatesFound += p.CandidatesFound;
            candidatesSized += p.CandidatesSized;
        }
        return new ScanProgress(finished, total, candidatesFound, candidatesSized, itemsFound, bytesFound);
    }

    // MARK: channel plumbing

    private abstract record Msg;
    private sealed record ItemMsg(ScanItem Item, string? Namespace) : Msg;
    private sealed record WarnMsg(ScanWarning Warning) : Msg;
    private sealed record ProgMsg(string ScannerId, ScannerProgress Progress) : Msg;
    private sealed record FinMsg(string ScannerId) : Msg;

    private sealed class ChannelSink : IScanSink
    {
        private readonly ChannelWriter<Msg> _writer;
        private readonly string _scannerId;
        private readonly string? _namespace;
        public ChannelSink(ChannelWriter<Msg> writer, string scannerId, string? ns)
        {
            _writer = writer;
            _scannerId = scannerId;
            _namespace = ns;
        }

        public ValueTask ItemAsync(ScanItem item, CancellationToken ct) => _writer.WriteAsync(new ItemMsg(item, _namespace), ct);
        public ValueTask WarningAsync(ScanWarning warning, CancellationToken ct) => _writer.WriteAsync(new WarnMsg(warning), ct);
        public ValueTask ProgressAsync(ScannerProgress progress, CancellationToken ct) => _writer.WriteAsync(new ProgMsg(_scannerId, progress), ct);
    }
}
