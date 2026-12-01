using DiskKeeperCore.FS;
using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;

namespace DiskKeeperCore.Cleanup;

/// <summary>
/// Every re-validation check, kept out of the engine so each is easy to test. All checks are read-only. Port
/// of the macOS <c>ItemValidator</c>, adapted to Win32: the <c>(device, inode)</c> fingerprint becomes
/// <c>(VolumeSerial, FileIndex)</c>, <c>lstat</c>/<c>realpath</c> become <see cref="IPathResolver"/> plus
/// attribute reads, and the libproc in-use probe becomes the Restart Manager probe.
/// </summary>
internal sealed class ItemValidator
{
    private readonly ProtectedPaths _guard;
    private readonly IPathResolver _resolver;
    private readonly IFileProbe _probe;
    private readonly FileSizer _sizer;
    private readonly ChangeTolerance _tolerance;
    private readonly int _maxProtectedScan;

    public ItemValidator(ProtectedPaths guard, IPathResolver resolver, IFileProbe probe,
        ChangeTolerance tolerance, int maxProtectedScan)
    {
        _guard = guard;
        _resolver = resolver;
        _probe = probe;
        _sizer = new FileSizer(probe);
        _tolerance = tolerance;
        _maxProtectedScan = maxProtectedScan;
    }

    /// <summary>Checks that need no filesystem access: tier and cleanup method.</summary>
    public List<CleanupBlocker> PolicyBlockers(ScanItem item)
    {
        var outList = new List<CleanupBlocker>();
        if (item.Tier == RiskTier.Keep) outList.Add(CleanupBlocker.KeepTier);
        switch (item.Cleanup.Kind)
        {
            case CleanupKind.None: outList.Add(CleanupBlocker.NotActionable); break;
            case CleanupKind.TrashWorktree: outList.Add(CleanupBlocker.MethodNotSupported("trashWorktree")); break;
            case CleanupKind.ToolCommand: outList.Add(CleanupBlocker.ToolCommandUnavailable); break;
            case CleanupKind.Trash: break;
        }
        return outList;
    }

    /// <summary>Bulk mode refuses anything that is not Safe-and-bulk-selectable (task requirement 5).</summary>
    public CleanupBlocker? BulkBlocker(ScanItem item, SelectionMode mode)
        => mode == SelectionMode.Bulk && !item.IsBulkSelectable ? CleanupBlocker.NotBulkSelectable : null;

    /// <summary>
    /// Fast filesystem checks and the plan-time identity fingerprint. Stops at the first fatal condition
    /// (missing, reparse point) but otherwise collects every applicable blocker.
    /// </summary>
    public (List<CleanupBlocker> Blockers, ItemFingerprint? Fingerprint) FastChecks(ScanItem item, ItemFingerprint? expected)
    {
        var outList = new List<CleanupBlocker>();

        // Protected-path guard, on both the lexical and the resolved path (catches a junction into a protected
        // area). Any denial blocks: for cleanup the item path is the thing being removed, so even a container
        // reason (an allowed root, a known folder) must stop it.
        var verdict = _guard.Check(item.Path);
        if (!verdict.IsAllowed && verdict.Denial is { } denial)
            outList.Add(CleanupBlocker.ProtectedPath(denial));

        // Parent chain: the parent must not resolve somewhere else (a junction swapped into an ancestor).
        // Checked before existence so a swapped parent is caught even when the item itself looks absent.
        string parent = ParentOf(item.Path);
        if (parent.Length > 0)
        {
            var pr = _resolver.Resolve(parent);
            if (pr.CouldNotResolve)
                outList.Add(CleanupBlocker.SymlinkInParentChain("(unresolvable)"));
            else if (!KeyEquals(WindowsPath.KeyComponents(pr.Path), WindowsPath.KeyComponents(parent)))
                outList.Add(CleanupBlocker.SymlinkInParentChain(pr.Path));
        }

        FileAttributes attrs;
        try
        {
            attrs = File.GetAttributes(item.Path);
        }
        catch (Exception ex) when (ex is FileNotFoundException or DirectoryNotFoundException)
        {
            outList.Add(CleanupBlocker.Missing);
            return (outList, null);
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or IOException)
        {
            outList.Add(CleanupBlocker.SizingFailed($"could not read attributes ({ex.GetType().Name})"));
            return (outList, null);
        }

        // Never move a reparse point (symlink / junction / mount / cloud placeholder): its real target could be
        // anywhere, and the scanner never offers one as cleanable.
        if ((attrs & FileAttributes.ReparsePoint) != 0)
        {
            outList.Add(CleanupBlocker.IsReparsePoint);
            return (outList, null);
        }

        var kind = (attrs & FileAttributes.Directory) != 0 ? ItemKind.Directory : ItemKind.File;
        var id = _probe.Identity(item.Path);
        var fingerprint = id is { } fid
            ? new ItemFingerprint(kind, fid.VolumeSerial, fid.FileIndex, true)
            : ItemFingerprint.OfKind(kind);

        if (expected is { } e && IdentityDiffers(e, fingerprint))
            outList.Add(CleanupBlocker.IdentityChanged);

        return (outList, fingerprint);
    }

    /// <summary>Slow check: re-measure and compare with the scan; a Safe folder must not hide protected content.</summary>
    public List<CleanupBlocker> ChangeCheck(ScanItem item, CancellationToken ct)
    {
        var outList = new List<CleanupBlocker>();
        if (item.IsVirtual) return outList;

        SizeReport report;
        try
        {
            report = _sizer.Size(item.Path, ct);
        }
        catch (FileSizerException ex) when (ex.Kind == FileSizerErrorKind.RootNotFound)
        {
            outList.Add(CleanupBlocker.Missing);
            return outList;
        }
        catch (FileSizerException ex)
        {
            outList.Add(CleanupBlocker.SizingFailed(ex.Message));
            return outList;
        }

        if (report.RootKind == SizeRootKind.ReparsePoint)
        {
            outList.Add(CleanupBlocker.IsReparsePoint);
            return outList;
        }

        bool isSafeDir = item.Tier == RiskTier.Safe && report.RootKind == SizeRootKind.Directory;
        if (isSafeDir && !report.IsComplete)
            outList.Add(CleanupBlocker.SizingFailed("some files inside could not be read"));
        if (isSafeDir)
        {
            var (names, complete) = ProtectedContentNames(item.Path, ct);
            if (names.Count > 0)
                outList.Add(CleanupBlocker.ContainsProtectedContent(names));
            else if (!complete)
                // Fail-closed: the scan hit the cap before walking the whole tree, so a protected file could be
                // hiding past it. We must not conclude 'no protected content' — leave the folder alone.
                outList.Add(CleanupBlocker.ProtectedContentScanIncomplete(_maxProtectedScan));
        }

        var detail = new ChangeDetail(item.SizeAllocated, report.AllocatedBytes, item.LastModified, report.NewestModification);

        // A missing scanned mtime fails closed.
        if (item.LastModified is not { } scannedModified)
        {
            outList.Add(CleanupBlocker.ChangedSinceScan(detail));
            return outList;
        }
        if (report.NewestModification is { } current &&
            (current - scannedModified).TotalSeconds > _tolerance.MtimeSlackSeconds)
        {
            outList.Add(CleanupBlocker.ChangedSinceScan(detail));
            return outList;
        }
        long slack = Math.Max(_tolerance.SizeSlackBytes, (long)(_tolerance.SizeSlackFraction * item.SizeAllocated));
        if (Math.Abs(report.AllocatedBytes - item.SizeAllocated) > slack)
            outList.Add(CleanupBlocker.ChangedSinceScan(detail));
        return outList;
    }

    /// <summary>
    /// In-use blockers from a snapshot. Fails closed: an unreadable snapshot blocks every file item. Virtual
    /// items are guarded by their tool and are not checked here (and v5b does not run them anyway).
    /// </summary>
    public List<CleanupBlocker> InUseBlockers(ScanItem item, InUseSnapshot snapshot)
    {
        var outList = new List<CleanupBlocker>();
        if (item.IsVirtual) return outList;
        if (!snapshot.Readable) { outList.Add(CleanupBlocker.InUseUnknown); return outList; }
        if (snapshot.Holders.TryGetValue(item.Path, out var holder))
            outList.Add(CleanupBlocker.InUse(holder.Name, holder.Pid));
        else if (snapshot.Unknown.Contains(item.Path))
            outList.Add(CleanupBlocker.InUseUnknown); // the probe could not check this item: never "not in use"
        return outList;
    }

    // MARK: Helpers

    private static bool IdentityDiffers(ItemFingerprint a, ItemFingerprint b)
    {
        if (a.Kind != b.Kind) return true;
        if (a.HasIdentity && b.HasIdentity)
            return a.VolumeSerial != b.VolumeSerial || a.FileIndex != b.FileIndex;
        return false; // identity unreadable on one side: cannot prove a change (kind already matched)
    }

    private static bool KeyEquals(IReadOnlyList<string> a, IReadOnlyList<string> b)
    {
        if (a.Count != b.Count) return false;
        for (int i = 0; i < a.Count; i++)
            if (!string.Equals(a[i], b[i], StringComparison.Ordinal)) return false;
        return true;
    }

    internal static string ParentOf(string path)
    {
        var comps = WindowsPath.Components(path);
        if (comps.Count <= 1) return string.Empty;
        return WindowsPath.Lexical(string.Join("\\", comps.Take(comps.Count - 1)));
    }

    /// <summary>
    /// Lists one directory's immediate entries. The real implementation enumerates on disk; a test can
    /// substitute one that throws, to simulate an unreadable subtree deterministically (a chmod-based test is
    /// unreliable because tests often run as root, which ignores permission bits). Mirrors the enumeration
    /// seam used in <see cref="FileSizer"/>.
    /// </summary>
    internal Func<string, EnumerationOptions, IEnumerable<FileSystemInfo>> DirectoryLister { get; set; }
        = static (dir, options) => new DirectoryInfo(dir).EnumerateFileSystemInfos("*", options);

    /// <summary>
    /// First five distinct protected basenames found below a Safe folder (<c>.git</c>, <c>.env</c>, keys, ...).
    /// Read-only, never follows reparse points, never reads content. Bounded by
    /// <see cref="CleanupOptions.MaxProtectedContentScan"/> entries.
    /// <para>Returns <c>Complete=false</c> when the scan could not prove the whole subtree holds no protected
    /// file, so the caller must fail closed. That happens when the cap cut the walk short (#184) <b>or</b> any
    /// directory or entry could not be read (#199): an unreadable subtree could be hiding a secret, so it is
    /// never treated as "no protected content". Finding a protected name is itself a complete answer.</para>
    /// </summary>
    internal (List<string> Names, bool Complete) ProtectedContentNames(string root, CancellationToken ct)
    {
        var found = new List<string>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        int budget = _maxProtectedScan;
        bool truncated = false;
        bool unreadable = false; // a directory or entry could not be read: the subtree cannot be proven clean (#199)
        var stack = new Stack<string>();
        stack.Push(root);
        // IgnoreInaccessible=false so an inaccessible entry throws instead of being skipped silently; we then
        // record the subtree as unreadable and fail closed, rather than concluding "no protected content".
        var options = new EnumerationOptions { IgnoreInaccessible = false, RecurseSubdirectories = false };
        while (stack.Count > 0 && found.Count < 5)
        {
            ct.ThrowIfCancellationRequested();
            string dir = stack.Pop();
            IEnumerator<FileSystemInfo> en;
            try { en = DirectoryLister(dir, options).GetEnumerator(); }
            catch (Exception ex) when (ex is UnauthorizedAccessException or IOException or System.Security.SecurityException)
            {
                // An unreadable directory cannot be shown to be free of protected content: fail closed (#199).
                unreadable = true;
                continue;
            }
            using (en)
            {
                while (found.Count < 5)
                {
                    ct.ThrowIfCancellationRequested();
                    FileSystemInfo entry;
                    try
                    {
                        if (!en.MoveNext()) break;
                        entry = en.Current;
                    }
                    catch (Exception ex) when (ex is UnauthorizedAccessException or IOException or System.Security.SecurityException)
                    {
                        // An entry in this directory could not be read: treat the subtree as unverifiable (#199).
                        unreadable = true;
                        break;
                    }
                    if (budget <= 0) { truncated = true; break; }
                    budget--;
                    FileAttributes a;
                    try { a = entry.Attributes; }
                    catch (Exception ex) when (ex is UnauthorizedAccessException or IOException)
                    {
                        unreadable = true;
                        continue;
                    }
                    string name = entry.Name;
                    if (MatchesProtectedBasename(name) && seen.Add(WindowsPath.Fold(name)))
                        found.Add(name);
                    if ((a & FileAttributes.Directory) != 0 && (a & FileAttributes.ReparsePoint) == 0)
                        stack.Push(entry.FullName);
                }
            }
            if (truncated) break;
        }
        // Complete only when we found protected content (a definitive answer) or walked the whole tree within
        // budget with every directory and entry readable. A cap cut-off (truncated) or any unreadable directory
        // or entry (unreadable) means we cannot conclude "clean" -> the caller must fail closed.
        bool complete = found.Count > 0 || (!truncated && !unreadable && stack.Count == 0);
        return (found, complete);
    }

    private static bool MatchesProtectedBasename(string name)
    {
        string folded = WindowsPath.Fold(name);
        foreach (var (template, _) in ProtectedPaths.BuiltInBasenames)
            if (GlobMatcher.Matches(WindowsPath.Fold(template), folded)) return true;
        return false;
    }
}
