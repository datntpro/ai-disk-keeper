using System.Runtime.InteropServices;

namespace DiskKeeperCore.Safety;

/// <summary>
/// Live <see cref="IInUseProbe"/> built on the Windows Restart Manager (<c>rstrtmgr.dll</c>). For each item
/// it opens a short session, registers the item's file (and, for a directory, only the files under it, up to a
/// bounded budget; the directory itself is never registered), and asks which processes hold those files. Read-only: it never restarts or shuts down anything, runs
/// no child process and needs no elevation to see the current user's own processes (PLAN §2.4, invariant 5).
/// Off Windows the probe reports "unreadable" so nothing is marked in use.
/// shortcut: Restart Manager reports open file handles and running images, not a process's working directory;
/// widen with full handle enumeration if a cwd-only hold needs catching. A directory with more than
/// <see cref="MaxFilesPerItem"/> files exceeds the budget and is reported "unknown" (blocked), never "free" (#216).
/// </summary>
public sealed class RestartManagerInUseProbe : IInUseProbe
{
    /// <summary>A directory item is probed file-by-file up to this many files (recursive). More = unknown, so blocked.</summary>
    public const int MaxFilesPerItem = 4096;

    /// <summary>
    /// A directory item may contain at most this many sub-directories (recursive). Empty directories cost a walk
    /// step but no file budget, so they need their own cap; more = unknown, so blocked (#235).
    /// </summary>
    public const int MaxDirsPerItem = 4096;

    /// <summary>Files registered per Restart Manager session; a large item is queried in several sessions.</summary>
    public const int FilesPerQuery = 256;

    /// <summary>Files to register for one item. <see cref="Failed"/> = they could not be listed (unknown, not "free").</summary>
    /// <param name="Dirs">The folder itself and every sub-folder walked: Restart Manager cannot see directory handles, so these are checked separately.</param>
    public readonly record struct ResourceSet(IReadOnlyList<string> Files, bool Failed, IReadOnlyList<string>? Dirs = null);

    /// <summary>Outcome of one Restart Manager query. <see cref="Ok"/> false = the API errored (unknown, not "free").</summary>
    public readonly record struct RmResult(bool Ok, ProcessHold? Holder);

    public delegate RmResult RmQuery(IReadOnlyList<string> resources, int selfPid);

    /// <summary>Does another process hold an open handle on this directory (a working directory, a watcher)? Restart Manager cannot tell.</summary>
    public delegate RmResult DirQuery(string directory, int selfPid);

    public static readonly RestartManagerInUseProbe Instance = new();

    private readonly Func<string, CancellationToken, ResourceSet> _resources;
    private readonly RmQuery _query;
    private readonly DirQuery? _dirQuery;
    private readonly bool _supported;

    public RestartManagerInUseProbe() : this(ResourceFilesFor, QueryRestartManager, OperatingSystem.IsWindows(), QueryDirectoryHandles) { }

    /// <summary>Seam for tests: a fake resource lister, Restart Manager query and (optional) directory-handle query.</summary>
    public RestartManagerInUseProbe(Func<string, CancellationToken, ResourceSet> resources, RmQuery query, bool supported = true,
        DirQuery? dirQuery = null)
    {
        _resources = resources;
        _query = query;
        _supported = supported;
        _dirQuery = dirQuery;
    }

    public InUseSnapshot Probe(IReadOnlyList<string> paths, CancellationToken ct)
    {
        if (!_supported) return InUseSnapshot.Unreadable;

        var holders = new Dictionary<string, ProcessHold>(StringComparer.Ordinal);
        var unknown = new HashSet<string>(StringComparer.Ordinal);
        int self = Environment.ProcessId;
        foreach (var path in paths)
        {
            ct.ThrowIfCancellationRequested();
            RmResult r;
            try
            {
                var set = _resources(path, ct);
                if (set.Failed) { unknown.Add(path); continue; }
                bool noDirs = set.Dirs is null || set.Dirs.Count == 0;
                if (set.Files.Count == 0 && noDirs) continue; // the item does not exist: the Missing blocker owns that
                r = set.Files.Count == 0 ? new RmResult(true, null) : QueryChunked(set.Files, self);
                // Restart Manager cannot see directory handles: ask about the folder and each sub-folder separately,
                // and only when no file holder was found already. Any error is unknown, never "free".
                if (r.Ok && r.Holder is null && _dirQuery is not null && set.Dirs is not null)
                {
                    foreach (var dir in set.Dirs)
                    {
                        ct.ThrowIfCancellationRequested();
                        var d = _dirQuery(dir, self);
                        if (!d.Ok) { r = new RmResult(false, null); break; }
                        if (d.Holder is not null) { r = d; break; }
                    }
                }
            }
            catch (OperationCanceledException) { throw; }
            catch { unknown.Add(path); continue; }

            // Fail closed (#212): an RM error is "unknown", never "nothing holds it".
            if (!r.Ok) unknown.Add(path);
            else if (r.Holder is { } holder) holders[path] = holder;
        }
        return InUseSnapshot.FromHolders(holders, unknown);
    }

    /// <summary>Queries in chunks; any errored chunk makes the whole item unknown, the first holder found wins.</summary>
    private RmResult QueryChunked(IReadOnlyList<string> files, int self)
    {
        ProcessHold? holder = null;
        for (int i = 0; i < files.Count; i += FilesPerQuery)
        {
            var chunk = files.Skip(i).Take(FilesPerQuery).ToList();
            var r = _query(chunk, self);
            if (!r.Ok) return new RmResult(false, null);
            holder ??= r.Holder;
        }
        return new RmResult(true, holder);
    }

    private static ResourceSet ResourceFilesFor(string path, CancellationToken ct)
        => ResourceFilesFor(path, MaxFilesPerItem, MaxDirsPerItem, ct);

    /// <summary>File-budget overload with the default directory cap; not cancellable. Tests only.</summary>
    internal static ResourceSet ResourceFilesFor(string path, int budget)
        => ResourceFilesFor(path, budget, MaxDirsPerItem, CancellationToken.None);

    /// <summary>
    /// The files to register for <paramref name="path"/>: the file itself, or for a directory every file beneath it
    /// (never the directory itself, and reparse points are not followed). An empty directory that was walked fully
    /// yields no files and is "free". Over <paramref name="fileBudget"/> files, over
    /// <paramref name="dirBudget"/> sub-directories, a cancelled <paramref name="ct"/>, or any listing error is
    /// <see cref="ResourceSet.Failed"/> = unknown, never "free" (#235).
    /// </summary>
    public static ResourceSet ResourceFilesFor(string path, int fileBudget, int dirBudget, CancellationToken ct)
        => ResourceFilesFor(path, fileBudget, dirBudget, ct, onEntry: null);

    /// <summary><paramref name="onEntry"/> runs once per enumerated entry (a seam for mid-walk cancellation tests).</summary>
    internal static ResourceSet ResourceFilesFor(string path, int fileBudget, int dirBudget, CancellationToken ct,
        Action? onEntry)
    {
        try
        {
            if (ct.IsCancellationRequested) return new ResourceSet(Array.Empty<string>(), true);
            if (File.Exists(path)) return new ResourceSet(new[] { path }, false);
            if (!Directory.Exists(path)) return new ResourceSet(Array.Empty<string>(), false);
        }
        catch { return new ResourceSet(Array.Empty<string>(), true); }

        var files = new List<string>(); // only the files inside: Restart Manager works on files, not directories (#264)
        var dirs = new List<string> { path }; // directories are checked for open handles separately
        try
        {
            var options = new EnumerationOptions
            {
                IgnoreInaccessible = false,
                RecurseSubdirectories = true,
                AttributesToSkip = 0, // reparse entries must reach the loop to be counted and to see ct (#252)
            };
            var entries = new System.IO.Enumeration.FileSystemEnumerable<(string Path, bool IsDir, bool IsReparse)>(
                path,
                (ref System.IO.Enumeration.FileSystemEntry e) =>
                    (e.ToFullPath(), e.IsDirectory, (e.Attributes & FileAttributes.ReparsePoint) != 0),
                options)
            {
                // Never follow a symlink or junction into another tree.
                ShouldRecursePredicate = (ref System.IO.Enumeration.FileSystemEntry e) =>
                    (e.Attributes & FileAttributes.ReparsePoint) == 0,
            };
            int fileCount = 0, dirCount = 0;
            foreach (var (entryPath, isDir, isReparse) in entries)
            {
                onEntry?.Invoke();
                if (ct.IsCancellationRequested) return new ResourceSet(files, true, dirs); // cancelled: unknown, not "free"
                if (isReparse)
                {
                    // Counted against the file budget but neither followed nor registered.
                    if (++fileCount > fileBudget) return new ResourceSet(files, true, dirs);
                    continue;
                }
                if (isDir)
                {
                    if (++dirCount > dirBudget) return new ResourceSet(files, true, dirs);
                    dirs.Add(entryPath);
                    continue;
                }
                if (++fileCount > fileBudget) return new ResourceSet(files, true, dirs); // budget exceeded: unknown, not "free"
                files.Add(entryPath);
            }
        }
        catch { return new ResourceSet(files, true, dirs); } // could not list the directory: unknown, not "free"
        return new ResourceSet(files, false, dirs);
    }

    private static RmResult QueryRestartManager(IReadOnlyList<string> resources, int self)
    {
        if (!OperatingSystem.IsWindows()) return new RmResult(false, null);
        return QueryWindows(resources, self);
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    private static RmResult QueryWindows(IReadOnlyList<string> resources, int self)
    {
        string sessionKey = Guid.NewGuid().ToString();
        int rc = RmStartSession(out uint session, 0, sessionKey);
        if (rc != 0) return new RmResult(false, null);
        try
        {
            rc = RmRegisterResources(session, (uint)resources.Count, resources.ToArray(), 0, null, 0, null);
            if (rc != 0) return new RmResult(false, null);

            uint needed = 0, have = 0, rebootReasons = 0;
            rc = RmGetList(session, out needed, ref have, null, ref rebootReasons);
            if (rc == 0 && needed == 0) return new RmResult(true, null);   // nothing holds it
            if (rc != 0 && rc != ERROR_MORE_DATA) return new RmResult(false, null);

            var info = new RM_PROCESS_INFO[needed];
            have = needed;
            rc = RmGetList(session, out needed, ref have, info, ref rebootReasons);
            if (rc != 0) return new RmResult(false, null);

            for (uint i = 0; i < have; i++)
            {
                int pid = info[i].Process.dwProcessId;
                if (pid == self || pid <= 0) continue;
                return new RmResult(true, new ProcessHold(pid, info[i].strAppName ?? string.Empty));
            }
            return new RmResult(true, null);
        }
        finally
        {
            RmEndSession(session);
        }
    }

    /// <summary>Process ids that cannot be a user's program: the idle process and the System process (kernel/driver handles).</summary>
    private static bool IsSystemPid(int pid) => pid <= 4;

    private static RmResult QueryDirectoryHandles(string directory, int self)
    {
        if (!OperatingSystem.IsWindows()) return new RmResult(false, null);
        try { return QueryDirectoryHandlesWindows(directory, self); }
        catch { return new RmResult(false, null); }
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    private static RmResult QueryDirectoryHandlesWindows(string directory, int self)
    {
        const uint FILE_READ_ATTRIBUTES = 0x80, ShareAll = 7, OPEN_EXISTING = 3, FILE_FLAG_BACKUP_SEMANTICS = 0x02000000;
        const int FileProcessIdsUsingFileInformation = 47;
        const int STATUS_INFO_LENGTH_MISMATCH = unchecked((int)0xC0000004);

        string name = directory.Length >= 2 && directory[1] == ':' && !directory.StartsWith(@"\\?\", StringComparison.Ordinal)
            ? @"\\?\" + directory : directory;
        using var handle = CreateFileW(name, FILE_READ_ATTRIBUTES, ShareAll, IntPtr.Zero, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, IntPtr.Zero);
        if (handle.IsInvalid) return new RmResult(false, null);

        int size = 4096;
        for (int attempt = 0; attempt < 8; attempt++, size *= 4)
        {
            IntPtr buf = Marshal.AllocHGlobal(size);
            try
            {
                int status = NtQueryInformationFile(handle, out _, buf, (uint)size, FileProcessIdsUsingFileInformation);
                if (status == STATUS_INFO_LENGTH_MISMATCH) continue;
                if (status != 0) return new RmResult(false, null);
                int count = Marshal.ReadInt32(buf, 0);
                for (int i = 0; i < count; i++)
                {
                    int pid = (int)(long)Marshal.ReadIntPtr(buf, IntPtr.Size + i * IntPtr.Size);
                    if (pid == self || IsSystemPid(pid)) continue;
                    string app = string.Empty;
                    try { app = System.Diagnostics.Process.GetProcessById(pid).ProcessName; } catch { }
                    return new RmResult(true, new ProcessHold(pid, app));
                }
                return new RmResult(true, null);
            }
            finally { Marshal.FreeHGlobal(buf); }
        }
        return new RmResult(false, null); // list kept growing: unknown
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct IoStatusBlock { public IntPtr Status; public IntPtr Information; }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFileW(
        string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

    [DllImport("ntdll.dll")]
    private static extern int NtQueryInformationFile(
        Microsoft.Win32.SafeHandles.SafeFileHandle file, out IoStatusBlock io, IntPtr info, uint length, int infoClass);

    // MARK: Restart Manager interop

    private const int ERROR_MORE_DATA = 234;
    private const int CCH_RM_MAX_APP_NAME = 255;
    private const int CCH_RM_MAX_SVC_NAME = 63;

    [StructLayout(LayoutKind.Sequential)]
    private struct RM_UNIQUE_PROCESS
    {
        public int dwProcessId;
        public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct RM_PROCESS_INFO
    {
        public RM_UNIQUE_PROCESS Process;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = CCH_RM_MAX_APP_NAME + 1)]
        public string strAppName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = CCH_RM_MAX_SVC_NAME + 1)]
        public string strServiceShortName;
        public uint ApplicationType;
        public uint AppStatus;
        public uint TSSessionId;
        [MarshalAs(UnmanagedType.Bool)]
        public bool bRestartable;
    }

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    private static extern int RmStartSession(out uint pSessionHandle, int dwSessionFlags, string strSessionKey);

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    private static extern int RmRegisterResources(
        uint pSessionHandle,
        uint nFiles, string[] rgsFilenames,
        uint nApplications, RM_UNIQUE_PROCESS[]? rgApplications,
        uint nServices, string[]? rgsServiceNames);

    [DllImport("rstrtmgr.dll")]
    private static extern int RmGetList(
        uint dwSessionHandle,
        out uint pnProcInfoNeeded,
        ref uint pnProcInfo,
        [In, Out] RM_PROCESS_INFO[]? rgAffectedApps,
        ref uint lpdwRebootReasons);

    [DllImport("rstrtmgr.dll")]
    private static extern int RmEndSession(uint pSessionHandle);
}
