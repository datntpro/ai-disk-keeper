using System.Runtime.InteropServices;

namespace DiskKeeperCore.Safety;

/// <summary>
/// Live <see cref="IInUseProbe"/> built on the Windows Restart Manager (<c>rstrtmgr.dll</c>). For each item
/// it opens a short session, registers the item's file (and, for a directory, a bounded set of files inside
/// it), and asks which processes hold those files. Read-only: it never restarts or shuts down anything, runs
/// no child process and needs no elevation to see the current user's own processes (PLAN §2.4, invariant 5).
/// Off Windows the probe reports "unreadable" so nothing is marked in use.
/// shortcut: Restart Manager reports open file handles and running images, not a process's working directory,
/// and a directory is probed only to a bounded top-level file count; widen with full handle enumeration if a
/// cwd-only hold needs catching. Limit: <see cref="MaxFilesPerDirectory"/> files sampled per directory item.
/// </summary>
public sealed class RestartManagerInUseProbe : IInUseProbe
{
    /// <summary>At most this many files are sampled inside a directory item before asking the Restart Manager.</summary>
    public const int MaxFilesPerDirectory = 64;

    /// <summary>Files to register for one item. <see cref="Failed"/> = they could not be listed (unknown, not "free").</summary>
    public readonly record struct ResourceSet(IReadOnlyList<string> Files, bool Failed);

    /// <summary>Outcome of one Restart Manager query. <see cref="Ok"/> false = the API errored (unknown, not "free").</summary>
    public readonly record struct RmResult(bool Ok, ProcessHold? Holder);

    public delegate RmResult RmQuery(IReadOnlyList<string> resources, int selfPid);

    public static readonly RestartManagerInUseProbe Instance = new();

    private readonly Func<string, ResourceSet> _resources;
    private readonly RmQuery _query;
    private readonly bool _supported;

    public RestartManagerInUseProbe() : this(ResourceFilesFor, QueryRestartManager, OperatingSystem.IsWindows()) { }

    /// <summary>Seam for tests: a fake resource lister and Restart Manager query.</summary>
    public RestartManagerInUseProbe(Func<string, ResourceSet> resources, RmQuery query, bool supported = true)
    {
        _resources = resources;
        _query = query;
        _supported = supported;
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
                var set = _resources(path);
                if (set.Failed) { unknown.Add(path); continue; }
                if (set.Files.Count == 0) continue; // the item does not exist: the Missing blocker owns that
                r = _query(set.Files, self);
            }
            catch (OperationCanceledException) { throw; }
            catch { unknown.Add(path); continue; }

            // Fail closed (#212): an RM error is "unknown", never "nothing holds it".
            if (!r.Ok) unknown.Add(path);
            else if (r.Holder is { } holder) holders[path] = holder;
        }
        return InUseSnapshot.FromHolders(holders, unknown);
    }

    private static ResourceSet ResourceFilesFor(string path)
    {
        try
        {
            if (File.Exists(path)) return new ResourceSet(new[] { path }, false);
            if (!Directory.Exists(path)) return new ResourceSet(Array.Empty<string>(), false);
        }
        catch { return new ResourceSet(Array.Empty<string>(), true); }

        var files = new List<string> { path }; // the directory handle itself, plus a bounded sample inside it
        try
        {
            var options = new EnumerationOptions { IgnoreInaccessible = false, RecurseSubdirectories = false };
            foreach (var f in Directory.EnumerateFiles(path, "*", options))
            {
                files.Add(f);
                if (files.Count >= MaxFilesPerDirectory + 1) break;
            }
        }
        catch { return new ResourceSet(files, true); } // could not list the directory: unknown, not "free"
        return new ResourceSet(files, false);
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
