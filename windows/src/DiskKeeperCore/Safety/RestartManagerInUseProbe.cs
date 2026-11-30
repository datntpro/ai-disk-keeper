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

    public static readonly RestartManagerInUseProbe Instance = new();

    public InUseSnapshot Probe(IReadOnlyList<string> paths, CancellationToken ct)
    {
        if (!OperatingSystem.IsWindows()) return InUseSnapshot.Unreadable;

        var holders = new Dictionary<string, ProcessHold>(StringComparer.Ordinal);
        int self = Environment.ProcessId;
        foreach (var path in paths)
        {
            ct.ThrowIfCancellationRequested();
            var resources = ResourceFilesFor(path);
            if (resources.Count == 0) continue;
            if (HolderOf(resources, self) is ProcessHold holder)
                holders[path] = holder;
        }
        return InUseSnapshot.FromHolders(holders);
    }

    private static IReadOnlyList<string> ResourceFilesFor(string path)
    {
        try
        {
            if (File.Exists(path)) return new[] { path };
            if (!Directory.Exists(path)) return Array.Empty<string>();
        }
        catch { return Array.Empty<string>(); }

        var files = new List<string> { path }; // the directory handle itself, plus a bounded sample inside it
        try
        {
            var options = new EnumerationOptions { IgnoreInaccessible = true, RecurseSubdirectories = false };
            foreach (var f in Directory.EnumerateFiles(path, "*", options))
            {
                files.Add(f);
                if (files.Count >= MaxFilesPerDirectory + 1) break;
            }
        }
        catch { /* best effort: the directory handle alone is still registered */ }
        return files;
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    private static ProcessHold? HolderOf(IReadOnlyList<string> resources, int self)
    {
        string sessionKey = Guid.NewGuid().ToString();
        int rc = RmStartSession(out uint session, 0, sessionKey);
        if (rc != 0) return null;
        try
        {
            rc = RmRegisterResources(session, (uint)resources.Count, resources.ToArray(), 0, null, 0, null);
            if (rc != 0) return null;

            uint needed = 0, have = 0, rebootReasons = 0;
            rc = RmGetList(session, out needed, ref have, null, ref rebootReasons);
            if (needed == 0) return null;                       // nothing holds it
            if (rc != 0 && rc != ERROR_MORE_DATA) return null;

            var info = new RM_PROCESS_INFO[needed];
            have = needed;
            rc = RmGetList(session, out needed, ref have, info, ref rebootReasons);
            if (rc != 0) return null;

            for (uint i = 0; i < have; i++)
            {
                int pid = info[i].Process.dwProcessId;
                if (pid == self || pid <= 0) continue;
                return new ProcessHold(pid, info[i].strAppName ?? string.Empty);
            }
            return null;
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
