using System.Diagnostics;
using DiskKeeperCore.Cleanup;
using DiskKeeperCore.FS;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>W-SEC1: Recycle Bin confirmation (#214), parent pin + post-move identity (#211), in-use fail-closed (#212).</summary>
public class DeletionSafetyTests
{
    // MARK: #214 delete-sink + precheck (portable, no COM)

    [Fact]
    public void Sink_without_recycle_flag_cancels_and_refuses()
    {
        var t = new RecycleDeleteTracker();
        Assert.Equal(RecycleDeleteTracker.HrErrorCancelled, t.PreDelete(0));
        t.PostDelete(0, @"C:\$Recycle.Bin\x"); // even if the shell then reports success
        var r = t.ToResult(aborted: false);
        Assert.False(r.Success);
        Assert.True(r.Unsupported);
        Assert.Contains("left alone", r.Error);
    }

    [Fact]
    public void Sink_with_recycle_flag_and_path_succeeds()
    {
        var t = new RecycleDeleteTracker();
        Assert.Equal(0, t.PreDelete(RecycleDeleteTracker.TsfDeleteRecycleIfPossible));
        t.PostDelete(0, @"C:\$Recycle.Bin\S-1\$R123");
        var r = t.ToResult(false);
        Assert.True(r.Success);
        Assert.Equal(@"C:\$Recycle.Bin\S-1\$R123", r.RecycledPath);
    }

    [Fact]
    public void Sink_success_without_recycled_path_is_not_success()
    {
        var t = new RecycleDeleteTracker();
        t.PreDelete(RecycleDeleteTracker.TsfDeleteRecycleIfPossible);
        t.PostDelete(0, null);
        Assert.False(t.ToResult(false).Success);
    }

    [Fact]
    public void Sink_failed_hresult_or_aborted_is_failure()
    {
        var t = new RecycleDeleteTracker();
        t.PreDelete(RecycleDeleteTracker.TsfDeleteRecycleIfPossible);
        t.PostDelete(unchecked((int)0x80004005), @"C:\x");
        Assert.False(t.ToResult(false).Success);

        var t2 = new RecycleDeleteTracker();
        t2.PreDelete(RecycleDeleteTracker.TsfDeleteRecycleIfPossible);
        t2.PostDelete(0, @"C:\x");
        Assert.False(t2.ToResult(aborted: true).Success);
    }

    [Theory]
    [InlineData(DriveType.Removable)]
    [InlineData(DriveType.Network)]
    [InlineData(DriveType.Unknown)]
    [InlineData(DriveType.NoRootDirectory)]
    public void Precheck_refuses_volumes_without_a_bin(DriveType type)
    {
        var r = RecycleBinPrecheck.Evaluate(@"E:\data\x", _ => type, _ => "NTFS");
        Assert.NotNull(r);
        Assert.True(r!.Value.Unsupported);
        Assert.False(string.IsNullOrEmpty(r.Value.Error));
    }

    [Fact]
    public void Precheck_refuses_unc_and_lookup_failures_but_allows_fixed()
    {
        Assert.NotNull(RecycleBinPrecheck.Evaluate(@"\\server\share\x", _ => DriveType.Fixed, _ => "NTFS"));
        Assert.NotNull(RecycleBinPrecheck.Evaluate(@"\\?\UNC\server\share\x", _ => DriveType.Fixed, _ => "NTFS"));
        Assert.NotNull(RecycleBinPrecheck.Evaluate(@"C:\x", _ => null, _ => "NTFS"));
        Assert.NotNull(RecycleBinPrecheck.Evaluate(@"C:\x", _ => throw new IOException(), _ => "NTFS"));
        Assert.Null(RecycleBinPrecheck.Evaluate(@"C:\x", _ => DriveType.Fixed, _ => "NTFS"));
    }

    [Fact]
    public void Exception_after_cancel_stays_a_refusal_not_a_failure()
    {
        var t = new RecycleDeleteTracker();
        t.PreDelete(0); // over quota: no recycle flag -> cancelled
        var r = t.ToResultOnException(RecycleDeleteTracker.HrErrorCancelled, "cancelled");
        Assert.True(r.Unsupported);
        Assert.Contains("left alone", r.Error);

        var other = new RecycleDeleteTracker();
        other.PreDelete(RecycleDeleteTracker.TsfDeleteRecycleIfPossible);
        var f = other.ToResultOnException(unchecked((int)0x80004005), "boom");
        Assert.False(f.Unsupported);
        Assert.False(f.Success);
    }

    [Theory]
    [InlineData("FAT32")]
    [InlineData("exFAT")]
    [InlineData("FAT")]
    [InlineData("")]
    [InlineData(null)]
    public void Precheck_refuses_fixed_volumes_without_stable_file_ids(string? fs)
    {
        var r = RecycleBinPrecheck.Evaluate(@"D:\x", _ => DriveType.Fixed, _ => fs);
        Assert.NotNull(r);
        Assert.True(r!.Value.Unsupported);
        Assert.Contains("left alone", r.Value.Error);
    }

    [Theory]
    [InlineData("NTFS")]
    [InlineData("ntfs")]
    [InlineData("ReFS")]
    public void Precheck_allows_ntfs_and_refs(string fs)
        => Assert.Null(RecycleBinPrecheck.Evaluate(@"D:\x", _ => DriveType.Fixed, _ => fs));

    [Fact]
    public void Precheck_refuses_when_file_system_lookup_throws()
        => Assert.NotNull(RecycleBinPrecheck.Evaluate(@"D:\x", _ => DriveType.Fixed, _ => throw new IOException()));

    // MARK: #212 Restart Manager probe (portable, fake RM)

    private static RestartManagerInUseProbe Rm(Func<string, CancellationToken, RestartManagerInUseProbe.ResourceSet>? res,
        RestartManagerInUseProbe.RmQuery query)
        => new(res ?? ((p, _) => new RestartManagerInUseProbe.ResourceSet(new[] { p }, false)), query, supported: true);

    [Fact]
    public void RmError_marks_path_unknown_not_free()
    {
        var snap = Rm(null, (_, _) => new(false, null)).Probe(new[] { @"C:\a" }, default);
        Assert.True(snap.Readable);
        Assert.Contains(@"C:\a", snap.Unknown);
        Assert.Empty(snap.Holders);
    }

    [Fact]
    public void RmThrow_and_unlistable_directory_are_unknown()
    {
        var snap = Rm((p, _) => p.EndsWith("dir") ? new(Array.Empty<string>(), true) : new(new[] { p }, false),
            (_, _) => throw new InvalidOperationException()).Probe(new[] { @"C:\dir", @"C:\f" }, default);
        Assert.Contains(@"C:\dir", snap.Unknown);
        Assert.Contains(@"C:\f", snap.Unknown);
    }

    [Fact]
    public void Rm_holder_and_clean_results_are_reported_without_unknown()
    {
        var snap = Rm(null, (r, _) => r[0] == @"C:\held" ? new(true, new ProcessHold(7, "a.exe")) : new(true, null))
            .Probe(new[] { @"C:\held", @"C:\free" }, default);
        Assert.Equal(7, snap.Holders[@"C:\held"].Pid);
        Assert.DoesNotContain(@"C:\free", snap.Holders.Keys);
        Assert.Empty(snap.Unknown);
    }

    [Fact]
    public void InUseBlockers_blocks_unknown_path()
    {
        var snap = InUseSnapshot.FromHolders(new Dictionary<string, ProcessHold>(),
            new HashSet<string>(StringComparer.Ordinal) { @"C:\a" });
        Assert.Contains(NewValidator().InUseBlockers(PlainItem(@"C:\a"), snap), b => b.Code == BlockerCode.InUseUnknown);
        Assert.Empty(NewValidator().InUseBlockers(PlainItem(@"C:\b"), snap));
    }

    private static ItemValidator NewValidator()
    {
        var guard = new ProtectedPaths(WindowsEnvironment.FromProfile(@"C:\Users\dat", @"C:\Users\dat\AppData\Local\Temp"),
            null, IdentityPathResolver.Instance);
        return new ItemValidator(guard, IdentityPathResolver.Instance, NullFileProbe.Instance, ChangeTolerance.Default, 100);
    }

    private static ScanItem PlainItem(string path) => ScanItem.Create(
        path: path, displayName: "x", tool: new ToolId("test"), category: ItemCategory.BuildArtifact,
        sizeAllocated: 1, sizeLogical: 1, fileCount: 1, lastModified: DateTimeOffset.UnixEpoch.AddYears(50),
        tier: RiskTier.Safe, explanation: "", ruleId: "rule.t", cleanup: CleanupMethod.Trash);

    // MARK: Engine tests on the real filesystem (Windows CI)

    private sealed class FakeTrash : ITrashAdapter
    {
        public Func<string, TrashResult> Behavior = p => TrashResult.Ok(p + @"\$recycled");
        public readonly List<string> Calls = new();
        public Action? OnCall;
        public TrashResult TrashToRecycleBin(string path)
        {
            Calls.Add(path);
            OnCall?.Invoke();
            return Behavior(path);
        }
    }

    private sealed class FakeProbe : IInUseProbe
    {
        public Func<IReadOnlyList<string>, InUseSnapshot> Behavior =
            _ => InUseSnapshot.FromHolders(new Dictionary<string, ProcessHold>());
        public readonly List<IReadOnlyList<string>> Calls = new();
        public InUseSnapshot Probe(IReadOnlyList<string> paths, CancellationToken ct) { Calls.Add(paths); return Behavior(paths); }
    }

    private sealed class FakePinner : IParentPinner
    {
        public Func<string, ParentPin?> Behavior = _ => new ParentPin(ItemFingerprint.OfKind(ItemKind.Directory));
        public int Open;
        public ParentPin? Pin(string parentPath)
        {
            var p = Behavior(parentPath);
            if (p is null) return null;
            Open++;
            return new ParentPin(p.Fingerprint, new Releaser(this), p.CanVerifyPath ? () => p.CurrentPath() : null);
        }
        private sealed class Releaser : IDisposable
        {
            private readonly FakePinner _o;
            public Releaser(FakePinner o) => _o = o;
            public void Dispose() => _o.Open--;
        }
    }

    private sealed class RecycledIdentityProbe : IFileProbe
    {
        public FileIdentity? ForRecycled;
        public long? AllocatedSize(string path) => WindowsFileProbe.Default.AllocatedSize(path);
        public FileIdentity? Identity(string path)
            => path.EndsWith("$recycled", StringComparison.Ordinal) ? ForRecycled : WindowsFileProbe.Default.Identity(path);
    }

    private sealed class Lab : IDisposable
    {
        public string Base = Path.Combine(Path.GetTempPath(), "adk-sec1-" + Guid.NewGuid().ToString("N"));
        public string Home => Path.Combine(Base, "home");
        public string TempDir => Path.Combine(Home, "AppData", "Local", "Temp");
        public Lab() => Directory.CreateDirectory(TempDir);

        public string CreateFile(string rel)
        {
            string p = Path.Combine(Home, rel);
            Directory.CreateDirectory(Path.GetDirectoryName(p)!);
            File.WriteAllText(p, "x");
            return p;
        }

        public ScanItem ItemFor(string path)
        {
            var r = new FileSizer(WindowsFileProbe.Default).Size(path);
            return ScanItem.Create(path: path, displayName: Path.GetFileName(path), tool: new ToolId("test"),
                category: ItemCategory.BuildArtifact, sizeAllocated: r.AllocatedBytes, sizeLogical: r.LogicalBytes,
                fileCount: r.FileCount, lastModified: r.NewestModification, tier: RiskTier.Safe, explanation: "",
                ruleId: "rule." + Path.GetFileName(path), cleanup: CleanupMethod.Trash);
        }

        public CleanupEngine Engine(ITrashAdapter trash, IInUseProbe probe, IParentPinner pinner, IFileProbe? fp = null)
        {
            var env = WindowsEnvironment.FromProfile(Home, TempDir);
            var guard = new ProtectedPaths(env, null, Win32PathResolver.Instance);
            return new CleanupEngine(guard, Win32PathResolver.Instance, new AuditLog(Path.Combine(Base, "audit.jsonl")),
                trash, probe, fp ?? WindowsFileProbe.Default, null, null, pinner);
        }

        public void Dispose() { try { Directory.Delete(Base, true); } catch { } }
    }

    private static CleanupOutcome RunOne(CleanupEngine e, ScanItem item)
    {
        var plan = e.Plan(new[] { item });
        Assert.True(plan.Entries.Single().IsExecutable,
            string.Join(",", plan.Entries.Single().Blockers.Select(b => b.AuditReason)));
        return e.Execute(plan).Results.Single().Outcome;
    }

    [WindowsOnlyFact]
    public void Trash_success_without_recycled_path_is_failed_not_trashed()
    {
        using var lab = new Lab();
        var item = lab.ItemFor(lab.CreateFile(@"p\a.tmp"));
        var trash = new FakeTrash { Behavior = _ => TrashResult.Ok(null) };
        var outcome = RunOne(lab.Engine(trash, new FakeProbe(), new FakePinner()), item);
        Assert.IsType<CleanupOutcome.Failed>(outcome);
    }

    [WindowsOnlyFact]
    public void Non_recyclable_target_is_skipped_with_reason()
    {
        using var lab = new Lab();
        var item = lab.ItemFor(lab.CreateFile(@"p\b.tmp"));
        var trash = new FakeTrash { Behavior = _ => TrashResult.Refused("USB drives have no Recycle Bin") };
        var outcome = Assert.IsType<CleanupOutcome.Skipped>(RunOne(lab.Engine(trash, new FakeProbe(), new FakePinner()), item));
        var b = Assert.Single(outcome.Blockers);
        Assert.Equal(BlockerCode.TrashUnsupported, b.Code);
        Assert.Contains("USB", b.Message);
    }

    [WindowsOnlyFact]
    public void Parent_swapped_between_plan_and_execute_is_skipped()
    {
        using var lab = new Lab();
        var item = lab.ItemFor(lab.CreateFile(@"p\c.tmp"));
        var pinner = new FakePinner { Behavior = _ => new ParentPin(new ItemFingerprint(ItemKind.Directory, 1, 100, true)) };
        var trash = new FakeTrash();
        var engine = lab.Engine(trash, new FakeProbe(), pinner);
        var plan = engine.Plan(new[] { item });
        pinner.Behavior = _ => new ParentPin(new ItemFingerprint(ItemKind.Directory, 1, 999, true)); // swapped
        var outcome = Assert.IsType<CleanupOutcome.Skipped>(engine.Execute(plan).Results.Single().Outcome);
        Assert.Contains(outcome.Blockers, b => b.Code == BlockerCode.SymlinkInParentChain);
        Assert.Empty(trash.Calls);
    }

    [WindowsOnlyFact]
    public void Unpinnable_parent_at_execute_is_skipped()
    {
        using var lab = new Lab();
        var item = lab.ItemFor(lab.CreateFile(@"p\d.tmp"));
        var pinner = new FakePinner();
        var trash = new FakeTrash();
        var engine = lab.Engine(trash, new FakeProbe(), pinner);
        var plan = engine.Plan(new[] { item });
        pinner.Behavior = _ => null;
        var outcome = Assert.IsType<CleanupOutcome.Skipped>(engine.Execute(plan).Results.Single().Outcome);
        Assert.Contains(outcome.Blockers, b => b.Code == BlockerCode.SymlinkInParentChain);
        Assert.Empty(trash.Calls);
    }

    [WindowsOnlyFact]
    public void Parent_is_pinned_during_the_move_and_released_after()
    {
        using var lab = new Lab();
        var item = lab.ItemFor(lab.CreateFile(@"p\e.tmp"));
        var pinner = new FakePinner();
        int openDuringTrash = -1;
        var trash = new FakeTrash();
        trash.OnCall = () => openDuringTrash = pinner.Open;
        RunOne(lab.Engine(trash, new FakeProbe(), pinner), item);
        Assert.Equal(1, openDuringTrash);
        Assert.Equal(0, pinner.Open);
    }

    [WindowsOnlyFact]
    public void Moved_item_with_different_identity_is_failed_not_trashed()
    {
        using var lab = new Lab();
        var item = lab.ItemFor(lab.CreateFile(@"p\f.tmp"));
        var fp = new RecycledIdentityProbe { ForRecycled = new FileIdentity(1, 2, 1) };
        var outcome = Assert.IsType<CleanupOutcome.Failed>(
            RunOne(lab.Engine(new FakeTrash(), new FakeProbe(), new FakePinner(), fp), item));
        Assert.Contains("not the one that was planned", outcome.Error);
    }

    [WindowsOnlyFact]
    public void Moved_item_with_matching_identity_is_trashed()
    {
        using var lab = new Lab();
        string path = lab.CreateFile(@"p\g.tmp");
        var item = lab.ItemFor(path);
        var fp = new RecycledIdentityProbe { ForRecycled = WindowsFileProbe.Default.Identity(path) };
        Assert.IsType<CleanupOutcome.Trashed>(
            RunOne(lab.Engine(new FakeTrash(), new FakeProbe(), new FakePinner(), fp), item));
    }

    [WindowsOnlyFact]
    public void InUse_probe_unknown_at_execute_blocks()
    {
        using var lab = new Lab();
        var item = lab.ItemFor(lab.CreateFile(@"p\h.tmp"));
        var probe = new FakeProbe();
        var trash = new FakeTrash();
        var engine = lab.Engine(trash, probe, new FakePinner());
        var plan = engine.Plan(new[] { item });
        probe.Behavior = ps => InUseSnapshot.FromHolders(new Dictionary<string, ProcessHold>(),
            new HashSet<string>(ps, StringComparer.Ordinal)); // RM errored for this item
        var outcome = Assert.IsType<CleanupOutcome.Skipped>(engine.Execute(plan).Results.Single().Outcome);
        Assert.Contains(outcome.Blockers, b => b.Code == BlockerCode.InUseUnknown);
        Assert.Empty(trash.Calls);
    }

    [WindowsOnlyFact]
    public void InUse_probe_throwing_at_execute_blocks()
    {
        using var lab = new Lab();
        var item = lab.ItemFor(lab.CreateFile(@"p\i.tmp"));
        var probe = new FakeProbe();
        var engine = lab.Engine(new FakeTrash(), probe, new FakePinner());
        var plan = engine.Plan(new[] { item });
        probe.Behavior = _ => throw new InvalidOperationException("rm");
        var outcome = Assert.IsType<CleanupOutcome.Skipped>(engine.Execute(plan).Results.Single().Outcome);
        Assert.Contains(outcome.Blockers, b => b.Code == BlockerCode.InUseUnknown);
    }

    [WindowsOnlyFact]
    public void InUse_is_probed_per_item_right_before_each_move()
    {
        using var lab = new Lab();
        string aPath = lab.CreateFile(@"p\j1.tmp");
        var a = lab.ItemFor(aPath);
        var b = lab.ItemFor(lab.CreateFile(@"p\j2.tmp"));
        var probe = new FakeProbe();
        var fp = new RecycledIdentityProbe { ForRecycled = WindowsFileProbe.Default.Identity(aPath) };
        var engine = lab.Engine(new FakeTrash(), probe, new FakePinner(), fp);
        var plan = engine.Plan(new[] { a, b });
        probe.Calls.Clear();
        // Item b becomes held only after the plan: a per-item probe at execute must see it.
        probe.Behavior = ps => ps[0] == b.Path
            ? InUseSnapshot.FromHolders(new Dictionary<string, ProcessHold> { [b.Path] = new ProcessHold(9, "x.exe") })
            : InUseSnapshot.FromHolders(new Dictionary<string, ProcessHold>());
        var report = engine.Execute(plan);
        Assert.All(probe.Calls, c => Assert.Single(c));
        Assert.IsType<CleanupOutcome.Trashed>(report.Results[0].Outcome);
        var skipped = Assert.IsType<CleanupOutcome.Skipped>(report.Results[1].Outcome);
        Assert.Contains(skipped.Blockers, x => x.Code == BlockerCode.InUse);
    }

    // MARK: Real pinner + real IFileOperation (Windows CI)

    private static void Junction(string link, string target)
    {
        var r = DiskKeeperCore.Git.DefaultProcessRunner.Instance.Run(
            "cmd.exe", new[] { "/c", "mklink", "/J", link, target }, null, null, TimeSpan.FromSeconds(30), default);
        Assert.True(r.Succeeded, $"mklink /J failed: {r.Stderr}{r.Stdout}");
    }

    [WindowsOnlyFact]
    public void Real_pinner_and_real_recycle_bin_end_to_end_is_trashed()
    {
        using var lab = new Lab();
        string path = lab.CreateFile(@"p\real.tmp");
        var item = lab.ItemFor(path);
        var engine = lab.Engine(RecycleBinTrashAdapter.Instance, new FakeProbe(), new WindowsParentPinner(), WindowsFileProbe.Default);
        var plan = engine.Plan(new[] { item });
        Assert.True(plan.Entries.Single().IsExecutable, string.Join(",", plan.Entries.Single().Blockers.Select(b => b.AuditReason)));
        Assert.True(plan.Entries.Single().ParentFingerprint is { HasIdentity: true });
        var trashed = Assert.IsType<CleanupOutcome.Trashed>(engine.Execute(plan).Results.Single().Outcome);
        Assert.False(File.Exists(path));
        Assert.True(File.Exists(trashed.RecycledPath!), "recycled copy must exist in the bin");
        try { File.Delete(trashed.RecycledPath!); } catch { }
    }

    [WindowsOnlyFact]
    public void Real_pinner_refuses_a_junction_parent_at_plan_time()
    {
        using var lab = new Lab();
        string real = Path.Combine(lab.Home, "realdir");
        Directory.CreateDirectory(real);
        File.WriteAllText(Path.Combine(real, "f.tmp"), "x");
        string link = Path.Combine(lab.Home, "linkdir");
        Junction(link, real);
        var item = lab.ItemFor(Path.Combine(link, "f.tmp"));
        var trash = new FakeTrash();
        var engine = lab.Engine(trash, new FakeProbe(), new WindowsParentPinner());
        var plan = engine.Plan(new[] { item });
        Assert.False(plan.Entries.Single().IsExecutable);
        var outcome = Assert.IsType<CleanupOutcome.Skipped>(engine.Execute(plan).Results.Single().Outcome);
        Assert.Contains(outcome.Blockers, b => b.Code == BlockerCode.SymlinkInParentChain);
        Assert.Empty(trash.Calls);
        Assert.True(File.Exists(Path.Combine(real, "f.tmp")));
    }

    [WindowsOnlyFact]
    public void Real_pinner_refuses_parent_replaced_by_junction_between_plan_and_execute()
    {
        using var lab = new Lab();
        string path = lab.CreateFile(@"swap\f.tmp");
        string parent = Path.GetDirectoryName(path)!;
        var item = lab.ItemFor(path);
        var trash = new FakeTrash();
        var engine = lab.Engine(trash, new FakeProbe(), new WindowsParentPinner());
        var plan = engine.Plan(new[] { item });
        Assert.True(plan.Entries.Single().IsExecutable);

        string moved = parent + "_old";
        Directory.Move(parent, moved);
        Junction(parent, moved); // same path, now a junction
        var outcome = Assert.IsType<CleanupOutcome.Skipped>(engine.Execute(plan).Results.Single().Outcome);
        Assert.Contains(outcome.Blockers, b => b.Code == BlockerCode.SymlinkInParentChain);
        Assert.Empty(trash.Calls);
    }

    // A sharing violation surfaces as IOException or (access denied) UnauthorizedAccessException.
    private static void AssertRenameBlocked(Action rename)
    {
        var ex = Record.Exception(rename);
        Assert.True(ex is IOException or UnauthorizedAccessException, "rename should be blocked, got: " + (ex?.ToString() ?? "no exception"));
    }

    [WindowsOnlyFact]
    public void Held_pin_blocks_parent_rename_and_grandparent_rename_is_blocked_or_visible()
    {
        using var lab = new Lab();
        string path = lab.CreateFile(@"gp\parent\f.tmp");
        string parent = Path.GetDirectoryName(path)!;
        string grand = Path.GetDirectoryName(parent)!;
        using (var pin = new WindowsParentPinner().Pin(parent))
        {
            Assert.NotNull(pin);
            AssertRenameBlocked(() => Directory.Move(parent, parent + "_x"));
            // An ancestor rename is normally refused by NTFS while a handle is open below it. If it is ever
            // allowed, the pinned handle's final path must reveal it (the engine checks this before the move).
            string before = pin!.CurrentPath()!;
            Assert.NotNull(before);
            var ex = Record.Exception(() => Directory.Move(grand, grand + "_x"));
            if (ex is null)
                Assert.Contains("gp_x", pin.CurrentPath()!, StringComparison.OrdinalIgnoreCase);
            else
                Assert.True(ex is IOException or UnauthorizedAccessException, ex.ToString());
        }

        // During a real engine move the parent is pinned (rename attempted from inside the trash call).
        string path2 = lab.CreateFile(@"gp2\parent\g.tmp");
        string parent2 = Path.GetDirectoryName(path2)!;
        var item = lab.ItemFor(path2);
        Exception? renameError = null;
        var trash = new FakeTrash();
        trash.OnCall = () => { try { Directory.Move(parent2, parent2 + "_x"); } catch (Exception ex) { renameError = ex; } };
        var engine = lab.Engine(trash, new FakeProbe(), new WindowsParentPinner());
        engine.Execute(engine.Plan(new[] { item }));
        Assert.True(renameError is IOException or UnauthorizedAccessException, "parent rename must be blocked while pinned: " + renameError);
    }

    [WindowsOnlyFact]
    public void Unverifiable_pinned_path_refuses_the_move()
    {
        using var lab = new Lab();
        var item = lab.ItemFor(lab.CreateFile(@"p\unv.tmp"));
        var pinner = new FakePinner { Behavior = _ => new ParentPin(ItemFingerprint.OfKind(ItemKind.Directory), null, () => null) };
        var trash = new FakeTrash();
        var engine = lab.Engine(trash, new FakeProbe(), pinner);
        var outcome = Assert.IsType<CleanupOutcome.Skipped>(engine.Execute(engine.Plan(new[] { item })).Results.Single().Outcome);
        Assert.Contains(outcome.Blockers, b => b.Code == BlockerCode.SymlinkInParentChain && b.Message.Contains("unverifiable"));
        Assert.Empty(trash.Calls);
    }

    // MARK: #216 Restart Manager coverage

    private static string MakeTree(int top, int nested)
    {
        var root = Path.Combine(Path.GetTempPath(), "adk-rm-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(Path.Combine(root, "a", "b"));
        for (int i = 0; i < top; i++) File.WriteAllText(Path.Combine(root, $"t{i}.txt"), "x");
        for (int i = 0; i < nested; i++) File.WriteAllText(Path.Combine(root, "a", "b", $"n{i}.txt"), "x");
        return root;
    }

    [Fact]
    public void ResourceFiles_include_nested_files_and_every_top_level_file()
    {
        var root = MakeTree(top: 100, nested: 3);
        try
        {
            var set = RestartManagerInUseProbe.ResourceFilesFor(root, budget: 1000);
            Assert.False(set.Failed);
            Assert.Equal(103, set.Files.Count);
            Assert.DoesNotContain(root, set.Files);
            Assert.Contains(set.Files, f => f.EndsWith("n2.txt"));
            Assert.Contains(set.Files, f => f.EndsWith("t99.txt"));
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void ResourceFiles_many_empty_directories_exceed_dir_budget_and_fail()
    {
        var root = Path.Combine(Path.GetTempPath(), "adk-rm-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            for (int i = 0; i < 20; i++) Directory.CreateDirectory(Path.Combine(root, $"d{i}", "e"));
            // 40 empty dirs, zero files: the file budget alone would call this "free".
            Assert.True(RestartManagerInUseProbe.ResourceFilesFor(root, 1000, 10, CancellationToken.None).Failed);
            Assert.True(RestartManagerInUseProbe.ResourceFilesFor(root, 1000, 39, CancellationToken.None).Failed);
            Assert.False(RestartManagerInUseProbe.ResourceFilesFor(root, 1000, 40, CancellationToken.None).Failed);
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void ResourceFiles_cancelled_token_is_unknown_never_free()
    {
        var root = MakeTree(top: 50, nested: 50);
        try
        {
            using var cts = new CancellationTokenSource();
            cts.Cancel();
            Assert.True(RestartManagerInUseProbe.ResourceFilesFor(root, 1000, 1000, cts.Token).Failed);
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Probe_with_cancelled_token_throws_and_reports_nothing_free()
    {
        var root = MakeTree(top: 5, nested: 5);
        try
        {
            using var cts = new CancellationTokenSource();
            cts.Cancel();
            var probe = new RestartManagerInUseProbe(
                (p, ct) => RestartManagerInUseProbe.ResourceFilesFor(p, 1000, 1000, ct),
                (_, _) => new(true, null), supported: true);
            Assert.Throws<OperationCanceledException>(() => probe.Probe(new[] { root }, cts.Token));
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Walk_that_observes_cancellation_midway_returns_Failed()
    {
        var root = MakeTree(top: 50, nested: 50);
        try
        {
            using var cts = new CancellationTokenSource();
            int calls = 0;
            // A token source that cancels itself on the Nth poll: the walk must notice inside the loop.
            var set = RestartManagerInUseProbe.ResourceFilesFor(root, 100000, 100000, cts.Token,
                onEntry: () => { if (++calls == 10) cts.Cancel(); });
            Assert.True(set.Failed);
            Assert.True(calls < 50, "the walk stopped early");

            // And through Probe: that path is Unknown (blocked), never free.
            using var cts2 = new CancellationTokenSource();
            int n = 0;
            var probe = new RestartManagerInUseProbe(
                (p, ct) => RestartManagerInUseProbe.ResourceFilesFor(p, 100000, 100000, ct,
                    onEntry: () => { if (++n == 10) cts2.Cancel(); }),
                (_, _) => new(true, null), supported: true);
            var snap = probe.Probe(new[] { root }, cts2.Token);
            Assert.Contains(root, snap.Unknown);
            Assert.Empty(snap.Holders);
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Reparse_points_count_against_the_budget_and_are_not_followed()
    {
        var root = Path.Combine(Path.GetTempPath(), "adk-rm-" + Guid.NewGuid().ToString("N"));
        var outside = Path.Combine(Path.GetTempPath(), "adk-rm-out-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        Directory.CreateDirectory(outside);
        File.WriteAllText(Path.Combine(outside, "secret.txt"), "x");
        try
        {
            try
            {
                for (int i = 0; i < 5; i++) Directory.CreateSymbolicLink(Path.Combine(root, $"l{i}"), outside);
            }
            catch (Exception) { return; } // symlinks not permitted on this runner: nothing to assert
            var set = RestartManagerInUseProbe.ResourceFilesFor(root, 100, 100, CancellationToken.None);
            Assert.False(set.Failed);
            Assert.DoesNotContain(set.Files, f => f.EndsWith("secret.txt"));   // not followed
            Assert.True(RestartManagerInUseProbe.ResourceFilesFor(root, 4, 100, CancellationToken.None).Failed); // counted
        }
        finally { Directory.Delete(root, true); Directory.Delete(outside, true); }
    }

    [Fact]
    public void ResourceFiles_over_budget_is_unknown()
    {
        var root = MakeTree(top: 5, nested: 5);
        try
        {
            Assert.True(RestartManagerInUseProbe.ResourceFilesFor(root, budget: 9).Failed);
            Assert.False(RestartManagerInUseProbe.ResourceFilesFor(root, budget: 10).Failed);
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Large_item_is_queried_in_chunks_and_a_late_holder_is_found()
    {
        var files = Enumerable.Range(0, RestartManagerInUseProbe.FilesPerQuery * 2 + 5).Select(i => $@"C:\d\f{i}").ToList();
        var queries = new List<int>();
        var probe = Rm((_, _) => new(files, false), (r, _) =>
        {
            queries.Add(r.Count);
            return r.Contains(@"C:\d\f" + (files.Count - 1)) ? new(true, new ProcessHold(9, "x.exe")) : new(true, null);
        });
        var snap = probe.Probe(new[] { @"C:\d" }, default);
        Assert.Equal(3, queries.Count);
        Assert.Equal(9, snap.Holders[@"C:\d"].Pid);
    }

    [Fact]
    public void Errored_chunk_makes_item_unknown_and_budget_failure_is_unknown()
    {
        var files = Enumerable.Range(0, RestartManagerInUseProbe.FilesPerQuery + 1).Select(i => $@"C:\d\f{i}").ToList();
        int n = 0;
        var snap = Rm((_, _) => new(files, false), (_, _) => ++n == 2 ? new(false, null) : new(true, null))
            .Probe(new[] { @"C:\d" }, default);
        Assert.Contains(@"C:\d", snap.Unknown);

        var over = Rm((_, _) => new(Array.Empty<string>(), true), (_, _) => new(true, null)).Probe(new[] { @"C:\big" }, default);
        Assert.Contains(@"C:\big", over.Unknown);
    }

    // #213 L4: the cleanup guard carries rule-file protects.
    [Fact]
    public void CreateWithRuleProtects_blocks_rule_file_protected_path()
    {
        var root = Path.Combine(Path.GetTempPath(), "adk-l4-" + Guid.NewGuid().ToString("N"));
        var rules = Path.Combine(root, "rules");
        var profile = Path.Combine(root, "home");
        Directory.CreateDirectory(rules);
        Directory.CreateDirectory(Path.Combine(profile, "keepme"));
        try
        {
            var secret = Path.Combine(profile, "keepme", "secret1.txt");
            File.WriteAllText(secret, "x"); // exists, so the Missing blocker cannot be what stops it
            File.WriteAllText(Path.Combine(rules, "t.json"), """
            {"schemaVersion":1,"tool":{"id":"t","name":"T"},
             "protect":["%USERPROFILE%\\keepme\\secret*.txt"],
             "rules":[{"id":"t.r","title":"R","category":"aiToolData","paths":["%USERPROFILE%\\cache"],
                       "match":{"kind":"self"},"tier":"safe","explanation":"e"}]}
            """);
            var env = WindowsEnvironment.FromProfile(profile, Path.Combine(profile, "tmp"));
            var item = PlainItem(secret);

            var withProtects = CleanupEngine.CreateWithRuleProtects(env, rules).Plan(new[] { item }).Entries.Single();
            Assert.Contains(withProtects.Blockers, b => b.Code == BlockerCode.ProtectedPath);
            Assert.DoesNotContain(withProtects.Blockers, b => b.Code == BlockerCode.Missing);

            // control: the plain default guard has no rule-file protects, so it does not raise ProtectedPath.
            var without = CleanupEngine.CreateDefault(env).Plan(new[] { item }).Entries.Single();
            Assert.DoesNotContain(without.Blockers, b => b.Code == BlockerCode.ProtectedPath);
        }
        finally { Directory.Delete(root, true); }
    }

    // MARK: Held folders through the whole engine (#271)

    /// <summary>
    /// Starts a PowerShell child that signals readiness and then sleeps, optionally with a working directory or after
    /// running a prologue script. Dispose kills only that child.
    /// </summary>
    private sealed class ChildHolder : IDisposable
    {
        private readonly Process _child;
        private readonly string _ready;

        public ChildHolder(string prologue, string? workingDirectory)
        {
            _ready = Path.Combine(Path.GetTempPath(), "adk-held-ready-" + Guid.NewGuid().ToString("N"));
            var body = prologue + $"New-Item -ItemType File -Path '{_ready.Replace("'", "''")}' | Out-Null; Start-Sleep -Seconds 120";
            _child = Process.Start(new ProcessStartInfo("powershell.exe", new[] { "-NoProfile", "-NonInteractive", "-Command", body })
            { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = workingDirectory ?? string.Empty })!;
            var deadline = DateTime.UtcNow.AddSeconds(60);
            while (!File.Exists(_ready) && DateTime.UtcNow < deadline) Thread.Sleep(100);
            Assert.True(File.Exists(_ready), "the helper process never signalled that it holds the folder");
        }

        public void Dispose()
        {
            try { _child.Kill(); _child.WaitForExit(5000); } catch { }
            _child.Dispose();
            try { File.Delete(_ready); } catch { }
        }
    }

    private static string OpenDirectoryHandleScript(string dir, int shareMode) =>
        "$ErrorActionPreference = 'Stop'; Add-Type -Namespace Adk -Name Native -MemberDefinition '[System.Runtime.InteropServices.DllImport(\"kernel32.dll\", CharSet=System.Runtime.InteropServices.CharSet.Unicode, SetLastError=true)] public static extern System.IntPtr CreateFileW(string n, uint a, uint s, System.IntPtr sa, uint d, uint f, System.IntPtr t);'; " +
        $"$h=[Adk.Native]::CreateFileW('{dir.Replace("'", "''")}', [uint32]1, [uint32]{shareMode}, [IntPtr]::Zero, [uint32]3, [uint32]0x02000000, [IntPtr]::Zero); " +
        "if ($h -eq [IntPtr]::Zero -or $h -eq [IntPtr](-1)) { exit 3 }; ";

    private static string MakeFolderItemPath(Lab lab, string rel)
    {
        string dir = Path.Combine(lab.Home, rel);
        Directory.CreateDirectory(Path.Combine(dir, "sub"));
        File.WriteAllText(Path.Combine(dir, "a.txt"), "x");
        File.WriteAllText(Path.Combine(dir, "sub", "b.txt"), "x");
        return dir;
    }

    [WindowsOnlyFact]
    public void Folder_held_as_a_process_working_directory_ends_Failed_with_the_folder_intact()
    {
        using var lab = new Lab();
        string dir = MakeFolderItemPath(lab, @"p\held-cwd");
        var item = lab.ItemFor(dir);
        // Real pinner + real Recycle Bin; the probe says "free" on purpose (Restart Manager cannot see a working directory).
        var engine = lab.Engine(RecycleBinTrashAdapter.Instance, new FakeProbe(), new WindowsParentPinner(), WindowsFileProbe.Default);
        using var holder = new ChildHolder(prologue: "", workingDirectory: dir);

        var outcome = RunOne(engine, item);

        var failed = Assert.IsType<CleanupOutcome.Failed>(outcome);
        // The shell's own failure code is reported verbatim ("IFileOperation failed (hr=0x........)"), never a generic success.
        Assert.Matches(@"hr=0x[0-9A-F]{8}", failed.Error);
        Assert.True(Directory.Exists(dir), "the held folder must still be in place");
        Assert.True(File.Exists(Path.Combine(dir, "a.txt")));
        Assert.True(File.Exists(Path.Combine(dir, "sub", "b.txt")));
    }

    [WindowsOnlyTheory]
    [InlineData(3)]   // FILE_SHARE_READ | FILE_SHARE_WRITE: no delete sharing, like a file watcher
    [InlineData(7)]   // plus FILE_SHARE_DELETE
    public void Folder_with_an_open_directory_handle_is_never_half_moved(int shareMode)
    {
        using var lab = new Lab();
        string dir = MakeFolderItemPath(lab, @"p\held-handle" + shareMode);
        var item = lab.ItemFor(dir);
        var engine = lab.Engine(RecycleBinTrashAdapter.Instance, new FakeProbe(), new WindowsParentPinner(), WindowsFileProbe.Default);
        using var holder = new ChildHolder(OpenDirectoryHandleScript(dir, shareMode), workingDirectory: null);

        var outcome = RunOne(engine, item);

        switch (outcome)
        {
            case CleanupOutcome.Failed f:
                // Delete sharing denied: the move failed and nothing changed.
                Assert.Matches(@"hr=0x[0-9A-F]{8}", f.Error);
                Assert.True(Directory.Exists(dir));
                Assert.True(File.Exists(Path.Combine(dir, "sub", "b.txt")));
                break;
            case CleanupOutcome.Skipped:
                Assert.True(Directory.Exists(dir));
                break;
            case CleanupOutcome.Trashed t:
                // Only possible when the holder shared delete access: then the folder is wholly in the bin, wholly gone here.
                Assert.Equal(7, shareMode);
                Assert.False(Directory.Exists(dir));
                Assert.True(Directory.Exists(t.RecycledPath!) || File.Exists(t.RecycledPath!));
                try { Directory.Delete(t.RecycledPath!, true); } catch { }
                break;
            default:
                Assert.Fail("unexpected outcome " + outcome);
                break;
        }
    }
}
