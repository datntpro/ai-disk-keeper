using DiskKeeperCore.FS;
using DiskKeeperCore.Model;
using DiskKeeperCore.Rules;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Scan;

/// <summary>
/// Executes JSON rules read-only: expands each rule's <c>match</c> against the filesystem (dropping
/// guard-denied paths and overlaps, earlier rule wins), sizes every candidate with the
/// <see cref="FileSizer"/>, and builds a <see cref="ScanItem"/> with its tier and explanation. Port of the
/// macOS <c>RuleScanner</c>; the macOS owner check and Claude project attribution are deferred (see notes).
/// </summary>
public sealed class RuleScanner : IScanner
{
    public string Id => "rules";

    /// <summary>Load order = priority order for overlaps.</summary>
    private readonly IReadOnlyList<LoadedRule> _rules;

    private const int MaxCandidatesPerRule = 20_000;

    public RuleScanner(IReadOnlyList<LoadedRule> rules) => _rules = rules;
    public RuleScanner(RuleLoadResult loadResult) : this(loadResult.Rules) { }

    private readonly record struct Planned(LoadedRule Rule, string Path, bool IsDirectory);

    public async Task ScanAsync(ScanContext context, IScanSink sink, CancellationToken ct)
    {
        var planned = Expand(context, ct, out var guardDropped);
        await sink.ProgressAsync(new ScannerProgress(CandidatesFound: planned.Count, GuardDropped: guardDropped), ct);

        long totalBytes = 0;
        int sized = 0;
        var options = new ParallelOptions { MaxDegreeOfParallelism = context.MaxConcurrentSizing, CancellationToken = ct };
        await Parallel.ForEachAsync(planned, options, async (p, token) =>
        {
            SizeReport report;
            try
            {
                report = context.Sizer.Size(p.Path, token);
            }
            catch (FileSizerException ex) when (ex.Kind == FileSizerErrorKind.RootNotFound)
            {
                return; // vanished between expand and size, or tool not installed
            }
            catch (FileSizerException)
            {
                await sink.WarningAsync(new ScanWarning(
                    ScanWarning.Kind.PermissionDenied, $"cannot size {p.Path}", p.Path, p.Rule.Id), token);
                return;
            }

            var item = BuildItem(p, report, context.Now);
            Interlocked.Add(ref totalBytes, report.AllocatedBytes);
            Interlocked.Increment(ref sized);
            await sink.ItemAsync(item, token);
        });

        await sink.ProgressAsync(
            new ScannerProgress(CandidatesFound: planned.Count, CandidatesSized: sized, BytesFound: totalBytes, GuardDropped: guardDropped),
            ct);
    }

    // MARK: Phase 1 - expand (sequential, rule order)

    private List<Planned> Expand(ScanContext context, CancellationToken ct, out int guardDropped)
    {
        var planned = new List<Planned>();
        var claims = new PathClaimSet();
        guardDropped = 0;

        foreach (var rule in _rules)
        {
            ct.ThrowIfCancellationRequested();
            var expander = new CandidateExpander(rule, context.Guard, MaxCandidatesPerRule, ct);
            foreach (var candidate in expander.Expand())
            {
                if (!claims.Claim(candidate.Path)) continue; // overlaps an earlier rule's item: earlier wins
                planned.Add(new Planned(rule, candidate.Path, candidate.IsDirectory));
            }
            guardDropped += expander.GuardDropped;
        }
        return planned;
    }

    // MARK: Phase 2 - build the item

    private static ScanItem BuildItem(Planned p, SizeReport report, DateTimeOffset now)
    {
        var rule = p.Rule;
        var markers = ExistingMarkers(rule, p.Path);
        var facts = new ItemFacts(report.NewestModification, report.AllocatedBytes, markers);
        var tier = TierEvaluator.Evaluate(rule, facts, now);

        var flags = new HashSet<ItemFlag>(report.Flags);
        string name = rule.Match.Kind == MatchKind.Self
            ? rule.Title
            : LastComponent(p.Path) ?? p.Path;

        return ScanItem.Create(
            path: p.Path,
            displayName: name,
            tool: rule.Tool,
            category: rule.Category,
            sizeAllocated: report.AllocatedBytes,
            sizeLogical: report.LogicalBytes,
            fileCount: report.FileCount,
            lastModified: report.NewestModification,
            tier: tier,
            explanation: rule.Explanation,
            ruleId: rule.Id,
            cleanup: rule.Cleanup,
            requiresAppQuit: rule.RequiresAppQuit,
            flags: flags,
            localizedExplanation: LocalizedExplanations(rule),
            localizedTitle: rule.Match.Kind == MatchKind.Self ? LocalizedTitles(rule) : null);
    }

    private static Dictionary<string, string> LocalizedTitles(LoadedRule rule)
    {
        var map = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var (lang, text) in rule.Localized)
            if (!string.IsNullOrWhiteSpace(text.Title)) map[lang] = text.Title!;
        return map;
    }

    private static Dictionary<string, string> LocalizedExplanations(LoadedRule rule)
    {
        var map = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var (lang, text) in rule.Localized)
            if (!string.IsNullOrWhiteSpace(text.Explanation)) map[lang] = text.Explanation!;
        return map;
    }

    private static IReadOnlySet<string> ExistingMarkers(LoadedRule rule, string path)
    {
        var markers = new HashSet<string>(StringComparer.Ordinal);
        var parent = ParentOf(path);
        foreach (var when in rule.TierWhen)
        {
            var m = when.If.MarkerExists;
            if (m is null || markers.Contains(m)) continue;
            if (Exists(JoinChild(path, m)) || (parent is not null && Exists(JoinChild(parent, m))))
                markers.Add(m);
        }
        return markers;
    }

    private static bool Exists(string p)
    {
        try { return File.Exists(p) || Directory.Exists(p); }
        catch { return false; }
    }

    private static string JoinChild(string dir, string child) => dir.TrimEnd('\\', '/') + "\\" + child;

    private static string? ParentOf(string path)
    {
        var comps = WindowsPath.Components(path);
        if (comps.Count <= 1) return null;
        return WindowsPath.Lexical(string.Join("\\", comps.Take(comps.Count - 1)));
    }

    private static string? LastComponent(string path)
    {
        var comps = WindowsPath.Components(path);
        return comps.Count == 0 ? null : comps[^1];
    }
}
