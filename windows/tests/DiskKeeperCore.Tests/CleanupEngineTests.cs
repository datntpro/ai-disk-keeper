using DiskKeeperCore.Cleanup;
using DiskKeeperCore.FS;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using Xunit;

namespace DiskKeeperCore.Tests;

public class CleanupEngineTests
{
    private const string Home = @"C:\Users\dat";
    private const string Temp = @"C:\Users\dat\AppData\Local\Temp";

    // MARK: Test doubles

    private sealed class FakeTrash : ITrashAdapter
    {
        public readonly List<string> Trashed = new();
        public bool Unsupported;
        public string? FailWith;
        public TrashResult TrashToRecycleBin(string path)
        {
            if (Unsupported) return TrashResult.NotSupported;
            if (FailWith is not null) return TrashResult.Fail(FailWith);
            Trashed.Add(path);
            return TrashResult.Ok(path + @"\$recycled");
        }
    }

    private sealed class FakeInUseProbe : IInUseProbe
    {
        public bool Readable = true;
        public readonly Dictionary<string, ProcessHold> Holders = new(StringComparer.Ordinal);
        public InUseSnapshot Probe(IReadOnlyList<string> paths, CancellationToken ct)
            => Readable ? InUseSnapshot.FromHolders(Holders) : InUseSnapshot.Unreadable;
    }

    private sealed class FakeResolver : IPathResolver
    {
        private readonly Dictionary<string, string> _map;
        public FakeResolver(Dictionary<string, string> map) => _map = map;
        public PathResolution Resolve(string path)
            => PathResolution.Of(_map.TryGetValue(path, out var v) ? WindowsPath.Lexical(v) : WindowsPath.Lexical(path));
    }

    private static ScanItem Item(string path, RiskTier tier = RiskTier.Safe, long size = 1024,
        DateTimeOffset? mtime = null, string ruleId = "rule.test", CleanupMethod? cleanup = null,
        ItemCategory category = ItemCategory.BuildArtifact)
        => ScanItem.Create(
            path: path, displayName: "x", tool: new ToolId("test"), category: category,
            sizeAllocated: size, sizeLogical: size, fileCount: 1,
            lastModified: mtime ?? DateTimeOffset.UnixEpoch.AddYears(50),
            tier: tier, explanation: "", ruleId: ruleId, cleanup: cleanup ?? CleanupMethod.Trash);

    private static CleanupEngine Engine(ITrashAdapter trash, IInUseProbe? inUse = null,
        IPathResolver? resolver = null, IFileProbe? probe = null, AuditLog? audit = null,
        Func<DateTimeOffset>? now = null, CleanupOptions? options = null)
    {
        resolver ??= IdentityPathResolver.Instance;
        var guard = new ProtectedPaths(WindowsEnvironment.FromProfile(Home, Temp), null, resolver);
        audit ??= new AuditLog(Path.Combine(Path.GetTempPath(), "adk-audit-" + Guid.NewGuid().ToString("N") + ".jsonl"));
        return new CleanupEngine(guard, resolver, audit, trash, inUse ?? new FakeInUseProbe(),
            probe ?? NullFileProbe.Instance, options, now);
    }

    // MARK: Plan-logic tests (no real filesystem needed)

    [Fact]
    public void ReviewItemIsNeverBulkSelectable()
    {
        var engine = Engine(new FakeTrash());
        var review = Item(@"C:\Users\dat\proj\big.bin", tier: RiskTier.Review);
        var plan = engine.Plan(new[] { review }, SelectionMode.Bulk);
        var entry = plan.Entries.Single();
        Assert.False(entry.IsExecutable);
        Assert.Contains(entry.Blockers, b => b.Code == BlockerCode.NotBulkSelectable);
    }

    [Fact]
    public void SafeItemMayBeBulkSelectedButReviewMayBeIndividual()
    {
        var engine = Engine(new FakeTrash());
        var review = Item(@"C:\Users\dat\proj\big.bin", tier: RiskTier.Review);
        // Individual mode: no bulk blocker (it is still blocked by Missing on this non-Windows path, but not by bulk).
        var plan = engine.Plan(new[] { review }, SelectionMode.Individual);
        Assert.DoesNotContain(plan.Entries.Single().Blockers, b => b.Code == BlockerCode.NotBulkSelectable);
    }

    [Fact]
    public void KeepTierIsBlocked()
    {
        var engine = Engine(new FakeTrash());
        var keep = Item(@"C:\Users\dat\proj\keepme", tier: RiskTier.Keep);
        var plan = engine.Plan(new[] { keep });
        Assert.Contains(plan.Entries.Single().Blockers, b => b.Code == BlockerCode.KeepTier);
    }

    [Fact]
    public void DuplicateItemIdIsBlocked()
    {
        var engine = Engine(new FakeTrash());
        var a = Item(@"C:\Users\dat\proj\x", ruleId: "rule.dup");
        var b = Item(@"C:\Users\dat\proj\x", ruleId: "rule.dup"); // same id
        var plan = engine.Plan(new[] { a, b });
        Assert.Equal(2, plan.Entries.Count);
        Assert.Contains(plan.Entries[1].Blockers, x => x.Code == BlockerCode.Duplicate);
    }

    [Fact]
    public void ToolCommandAndWorktreeMethodsAreNotSupportedInV5b()
    {
        var engine = Engine(new FakeTrash());
        var tc = Item(@"C:\Users\dat\proj\a", cleanup: CleanupMethod.ToolCommand("x", new[] { "y" }));
        var wt = Item(@"C:\Users\dat\proj\b", cleanup: CleanupMethod.TrashWorktree(@"C:\Users\dat\repo"));
        var plan = engine.Plan(new[] { tc, wt });
        Assert.Contains(plan.Entries[0].Blockers, b => b.Code == BlockerCode.ToolCommandUnavailable);
        Assert.Contains(plan.Entries[1].Blockers, b => b.Code == BlockerCode.MethodNotSupported);
    }

    // MARK: Resolver fail-closed: a path resolving into a protected area is refused (junction attack, portable form)

    [Fact]
    public void PathResolvingIntoProtectedAreaIsBlocked()
    {
        // The item's lexical path looks innocent, but the resolver reports its real location under ~/.ssh.
        const string itemPath = @"C:\Users\dat\proj\linkdir";
        var resolver = new FakeResolver(new Dictionary<string, string> { [itemPath] = @"C:\Users\dat\.ssh" });
        var engine = Engine(new FakeTrash(), resolver: resolver);
        var plan = engine.Plan(new[] { Item(itemPath) });
        var entry = plan.Entries.Single();
        Assert.False(entry.IsExecutable);
        Assert.Contains(entry.Blockers, b => b.Code == BlockerCode.ProtectedPath);
    }

    [Fact]
    public void ParentResolvingElsewhereIsBlockedAsSymlinkInParentChain()
    {
        // Lexical path is allowed and exists-check will say Missing, but the parent resolves somewhere else.
        const string itemPath = @"C:\Users\dat\proj\sub\item";
        const string parent = @"C:\Users\dat\proj\sub";
        var resolver = new FakeResolver(new Dictionary<string, string> { [parent] = @"C:\Users\dat\other" });
        var engine = Engine(new FakeTrash(), resolver: resolver);
        var plan = engine.Plan(new[] { Item(itemPath) });
        Assert.Contains(plan.Entries.Single().Blockers, b => b.Code == BlockerCode.SymlinkInParentChain);
    }

    // MARK: Plan binding / lifecycle

    [Fact]
    public void ModifiedPlanIsRefused()
    {
        var engine = Engine(new FakeTrash());
        var plan = engine.Plan(new[] { Item(@"C:\Users\dat\proj\a") });
        // Drop the entries: a tampered plan with the same id but different content.
        var tampered = new CleanupPlan(plan.Id, plan.CreatedAt, Array.Empty<CleanupPlanEntry>());
        var ex = Assert.Throws<CleanupException>(() => engine.Execute(tampered));
        Assert.Equal(CleanupErrorKind.PlanModified, ex.Kind);
    }

    [Fact]
    public void PlanRunsExactlyOnce()
    {
        var engine = Engine(new FakeTrash());
        var plan = engine.Plan(new[] { Item(@"C:\Users\dat\proj\a", tier: RiskTier.Keep) });
        engine.Execute(plan);
        var ex = Assert.Throws<CleanupException>(() => engine.Execute(plan));
        Assert.Equal(CleanupErrorKind.PlanAlreadyExecuted, ex.Kind);
    }

    [Fact]
    public void UnknownPlanIsRefused()
    {
        var engine = Engine(new FakeTrash());
        var foreign = new CleanupPlan(Guid.NewGuid(), DateTimeOffset.Now, Array.Empty<CleanupPlanEntry>());
        var ex = Assert.Throws<CleanupException>(() => engine.Execute(foreign));
        Assert.Equal(CleanupErrorKind.UnknownPlan, ex.Kind);
    }

    [Fact]
    public void ExpiredPlanIsRefused()
    {
        var clock = new MutableClock(DateTimeOffset.UnixEpoch.AddYears(55));
        var engine = Engine(new FakeTrash(), now: clock.Now, options: new CleanupOptions { PlanLifetime = TimeSpan.FromMinutes(15) });
        var plan = engine.Plan(new[] { Item(@"C:\Users\dat\proj\a", tier: RiskTier.Keep) });
        clock.Value = clock.Value.AddMinutes(16);
        var ex = Assert.Throws<CleanupException>(() => engine.Execute(plan));
        Assert.Equal(CleanupErrorKind.PlanExpired, ex.Kind);
    }

    private sealed class MutableClock
    {
        public DateTimeOffset Value;
        public MutableClock(DateTimeOffset v) => Value = v;
        public DateTimeOffset Now() => Value;
    }

    // MARK: Audit log

    [Fact]
    public void AuditLogRecordsEachAction()
    {
        var auditPath = Path.Combine(Path.GetTempPath(), "adk-audit-" + Guid.NewGuid().ToString("N") + ".jsonl");
        var audit = new AuditLog(auditPath);
        var engine = Engine(new FakeTrash(), audit: audit);
        // A Keep item: deterministic "skipped" outcome on any platform (no filesystem needed).
        var plan = engine.Plan(new[] { Item(@"C:\Users\dat\proj\keep", tier: RiskTier.Keep, size: 4096, ruleId: "rule.audit") });
        engine.Execute(plan);

        var records = AuditLog.Read(auditPath);
        var rec = Assert.Single(records);
        Assert.Equal("recycleBin", rec.Method);
        Assert.Equal("skipped", rec.Result);
        Assert.Equal("rule.audit", rec.RuleId);
        Assert.Equal(4096, rec.Bytes);
        Assert.Contains("keepTier", rec.Reasons);
        try { File.Delete(auditPath); } catch { /* best effort */ }
    }

    [Fact]
    public void ExecuteThrowsWhenAuditLogCannotOpen()
    {
        // Point the audit log at a path whose parent is a regular file: opening must fail before any action.
        var blocker = Path.Combine(Path.GetTempPath(), "adk-notadir-" + Guid.NewGuid().ToString("N"));
        File.WriteAllText(blocker, "x");
        var audit = new AuditLog(Path.Combine(blocker, "audit.jsonl"));
        var engine = Engine(new FakeTrash(), audit: audit);
        var plan = engine.Plan(new[] { Item(@"C:\Users\dat\proj\a", tier: RiskTier.Keep) });
        var ex = Assert.Throws<CleanupException>(() => engine.Execute(plan));
        Assert.Equal(CleanupErrorKind.AuditLogUnavailable, ex.Kind);
        try { File.Delete(blocker); } catch { /* best effort */ }
    }

    // MARK: Windows-only, real filesystem (run on the windows-latest CI job)

    /// <summary>Round-trip: create a file, plan, execute, and confirm it went to the Recycle Bin and is restorable.</summary>
    [WindowsOnlyFact]
    public void RoundTrip_file_goes_to_recycle_bin_and_is_recoverable()
    {
        using var lab = new Lab();
        string file = lab.CreateFile(@"proj\junk.tmp", "delete me");
        var item = lab.ItemFor(file, RiskTier.Safe);

        var engine = lab.RealEngine(new FakeInUseProbe()); // probe empty: the fresh file is held by nobody
        var plan = engine.Plan(new[] { item });
        Assert.True(plan.Entries.Single().IsExecutable, Reasons(plan));

        var report = engine.Execute(plan);
        var result = report.Results.Single();
        var trashed = Assert.IsType<CleanupOutcome.Trashed>(result.Outcome);
        Assert.False(File.Exists(file), "the original file should be gone");
        Assert.False(string.IsNullOrEmpty(trashed.RecycledPath), "a Recycle Bin path should be reported");
        Assert.True(File.Exists(trashed.RecycledPath!), "the recycled copy should still exist (recoverable)");

        try { File.Delete(trashed.RecycledPath!); } catch { /* best effort cleanup */ }
    }

    /// <summary>ATTACK: a junction pointing into a protected area is refused; the real file behind it is never trashed.</summary>
    [WindowsOnlyFact]
    public void Attack_junction_into_protected_area_is_blocked()
    {
        using var lab = new Lab();
        string ssh = lab.CreateDir(".ssh");
        string secret = lab.CreateFile(@".ssh\config", "Host example");  // "config" is not a protected basename
        string link = Path.Combine(lab.Home, "proj", "linkdir");
        Directory.CreateDirectory(Path.Combine(lab.Home, "proj"));
        Lab.MakeJunction(link, ssh);

        var item = Item(Path.Combine(link, "config"), tier: RiskTier.Safe);
        var engine = lab.RealEngine(new FakeInUseProbe());
        var plan = engine.Plan(new[] { item });
        var entry = plan.Entries.Single();
        Assert.False(entry.IsExecutable);
        Assert.Contains(entry.Blockers, b => b.Code == BlockerCode.ProtectedPath);

        var report = engine.Execute(plan);
        Assert.IsType<CleanupOutcome.Skipped>(report.Results.Single().Outcome);
        Assert.True(File.Exists(secret), "the protected file must not have been trashed");
    }

    /// <summary>ATTACK: an item that grew after the scan is refused at execute time.</summary>
    [WindowsOnlyFact]
    public void Attack_item_changed_after_scan_is_skipped()
    {
        using var lab = new Lab();
        string file = lab.CreateFile(@"proj\grow.tmp", "small");
        var item = lab.ItemFor(file, RiskTier.Safe);

        var engine = lab.RealEngine(new FakeInUseProbe());
        var plan = engine.Plan(new[] { item });
        Assert.True(plan.Entries.Single().IsExecutable, Reasons(plan));

        File.WriteAllBytes(file, new byte[3 * 1024 * 1024]); // grow past the 1 MiB slack
        var report = engine.Execute(plan);
        var skipped = Assert.IsType<CleanupOutcome.Skipped>(report.Results.Single().Outcome);
        Assert.Contains(skipped.Blockers, b => b.Code == BlockerCode.ChangedSinceScan);
        Assert.True(File.Exists(file), "a changed item must not be trashed");
    }

    /// <summary>ATTACK: an item a process holds is refused at execute time (probe reports a holder).</summary>
    [WindowsOnlyFact]
    public void Attack_in_use_item_is_skipped()
    {
        using var lab = new Lab();
        string file = lab.CreateFile(@"proj\busy.tmp", "x");
        var item = lab.ItemFor(file, RiskTier.Safe);

        var probe = new FakeInUseProbe();
        probe.Holders[WindowsPath.Lexical(file)] = new ProcessHold(4321, "holder.exe");
        var engine = lab.RealEngine(probe);
        var plan = engine.Plan(new[] { item });
        var report = engine.Execute(plan);
        var skipped = Assert.IsType<CleanupOutcome.Skipped>(report.Results.Single().Outcome);
        Assert.Contains(skipped.Blockers, b => b.Code == BlockerCode.InUse);
        Assert.True(File.Exists(file), "an in-use item must not be trashed");
    }

    /// <summary>Fail-closed: when the in-use probe cannot read the process table, the item is left alone.</summary>
    [WindowsOnlyFact]
    public void FailClosed_unreadable_in_use_probe_skips()
    {
        using var lab = new Lab();
        string file = lab.CreateFile(@"proj\x.tmp", "x");
        var item = lab.ItemFor(file, RiskTier.Safe);
        var engine = lab.RealEngine(new FakeInUseProbe { Readable = false });
        var plan = engine.Plan(new[] { item });
        var report = engine.Execute(plan);
        var skipped = Assert.IsType<CleanupOutcome.Skipped>(report.Results.Single().Outcome);
        Assert.Contains(skipped.Blockers, b => b.Code == BlockerCode.InUseUnknown);
        Assert.True(File.Exists(file));
    }

    /// <summary>A Safe folder holding a protected file (.env) is refused.</summary>
    [WindowsOnlyFact]
    public void SafeFolderContainingProtectedContentIsBlocked()
    {
        using var lab = new Lab();
        string dir = lab.CreateDir(@"proj\cache");
        File.WriteAllText(Path.Combine(dir, "data.bin"), "stuff");
        File.WriteAllText(Path.Combine(dir, ".env"), "SECRET=1");
        var item = lab.ItemFor(dir, RiskTier.Safe);
        var engine = lab.RealEngine(new FakeInUseProbe());
        var plan = engine.Plan(new[] { item });
        Assert.Contains(plan.Entries.Single().Blockers, b => b.Code == BlockerCode.ContainsProtectedContent);
    }

    private static string Reasons(CleanupPlan plan) =>
        string.Join("; ", plan.Entries.SelectMany(e => e.Blockers).Select(b => b.AuditReason));

    /// <summary>A temp lab with a fake %USERPROFILE% / %TEMP% so the real guard allows the test files.</summary>
    private sealed class Lab : IDisposable
    {
        public string Base { get; }
        public string Home { get; }
        public string TempDir { get; }

        public Lab()
        {
            Base = Path.Combine(Path.GetTempPath(), "adk-cleanup-" + Guid.NewGuid().ToString("N"));
            Home = Path.Combine(Base, "home");
            TempDir = Path.Combine(Home, "AppData", "Local", "Temp");
            Directory.CreateDirectory(TempDir);
        }

        public string CreateDir(string rel)
        {
            string p = Path.Combine(Home, rel);
            Directory.CreateDirectory(p);
            return p;
        }

        public string CreateFile(string rel, string content)
        {
            string p = Path.Combine(Home, rel);
            Directory.CreateDirectory(Path.GetDirectoryName(p)!);
            File.WriteAllText(p, content);
            return p;
        }

        public ScanItem ItemFor(string path, RiskTier tier)
        {
            var report = new FileSizer(WindowsFileProbe.Default).Size(path);
            return ScanItem.Create(
                path: path, displayName: Path.GetFileName(path), tool: new ToolId("test"),
                category: ItemCategory.BuildArtifact, sizeAllocated: report.AllocatedBytes,
                sizeLogical: report.LogicalBytes, fileCount: report.FileCount,
                lastModified: report.NewestModification, tier: tier, explanation: "",
                ruleId: "rule.lab", cleanup: CleanupMethod.Trash);
        }

        public CleanupEngine RealEngine(IInUseProbe inUse)
        {
            var env = WindowsEnvironment.FromProfile(Home, TempDir);
            var guard = new ProtectedPaths(env, null, Win32PathResolver.Instance);
            var audit = new AuditLog(Path.Combine(Base, "audit.jsonl"));
            return new CleanupEngine(guard, Win32PathResolver.Instance, audit,
                RecycleBinTrashAdapter.Instance, inUse, WindowsFileProbe.Default);
        }

        public static void MakeJunction(string link, string target)
        {
            var result = DiskKeeperCore.Git.DefaultProcessRunner.Instance.Run(
                "cmd.exe", new[] { "/c", "mklink", "/J", link, target }, null, null, TimeSpan.FromSeconds(30), default);
            Assert.True(result.Succeeded, $"mklink /J failed: {result.Stderr}{result.Stdout}");
        }

        public void Dispose()
        {
            try { Directory.Delete(Base, recursive: true); } catch { /* best effort */ }
        }
    }
}
