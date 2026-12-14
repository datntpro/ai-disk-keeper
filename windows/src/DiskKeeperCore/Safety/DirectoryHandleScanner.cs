using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace DiskKeeperCore.Safety;

/// <summary>
/// Finds other processes that hold an open handle on a directory (a working directory, a folder watcher), or on
/// anything inside it. Restart Manager cannot see these, and the Recycle Bin move succeeds under them.
/// One snapshot of the system handle table is taken per call; each file-type handle of the current user's other
/// processes is duplicated and its final path compared with the directories. Read-only: nothing is closed,
/// restarted or changed. Processes it cannot open (other users, services, protected processes) are not seen.
/// Any failure, a timeout or a 32-bit process is reported as "could not tell" (unknown), never "free".
/// </summary>
[SupportedOSPlatform("windows")]
internal static class DirectoryHandleScanner
{
    private static readonly TimeSpan Budget = TimeSpan.FromSeconds(30);

    private const int SystemExtendedHandleInformation = 0x40;
    private const int StatusInfoLengthMismatch = unchecked((int)0xC0000004);
    private const uint FileReadAttributes = 0x80, ShareAll = 7, OpenExisting = 3, BackupSemantics = 0x02000000;
    private const uint ProcessDupHandle = 0x40, DuplicateSameAccess = 2;
    // GetFileType: directory handles report 0 (unknown) or 1 (disk); consoles (2) and pipes (3) are skipped.
    private const uint FileTypeChar = 2, FileTypePipe = 3;
    /// <summary>Counters of the last scan, for diagnostics in test failures.</summary>
    internal static volatile string LastStats = "not run";

    private const int EntrySize = 40; // SYSTEM_HANDLE_TABLE_ENTRY_INFO_EX on 64-bit Windows

    public static RestartManagerInUseProbe.DirResult Query(IReadOnlyList<string> directories, int self, CancellationToken ct)
    {
        var none = new Dictionary<string, ProcessHold>();
        var failed = new RestartManagerInUseProbe.DirResult(false, none);
        if (IntPtr.Size != 8) return failed;

        // The scan runs on its own thread so a handle that blocks (a pipe) cannot hang the cleanup: on timeout it is
        // abandoned and the result is unknown.
        RestartManagerInUseProbe.DirResult result = failed;
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var worker = new Thread(() =>
        {
            try { result = Scan(directories, self, cts.Token); }
            catch { result = failed; }
        }) { IsBackground = true };
        worker.Start();
        if (!worker.Join(Budget))
        {
            cts.Cancel();
            ct.ThrowIfCancellationRequested();
            return failed;
        }
        ct.ThrowIfCancellationRequested();
        return result;
    }

    private static RestartManagerInUseProbe.DirResult Scan(IReadOnlyList<string> directories, int self, CancellationToken ct)
    {
        var failed = new RestartManagerInUseProbe.DirResult(false, new Dictionary<string, ProcessHold>());
        var opened = new List<SafeFileHandle>();
        var processes = new Dictionary<int, SafeProcessHandle?>();
        try
        {
            // Open each directory (read attributes only, sharing everything) to learn its final path and the File object type.
            var roots = new List<(string Original, string Exact)>();
            ushort fileTypeIndex = 0;
            foreach (var dir in directories)
            {
                var h = CreateFileW(@"\\?\" + dir.TrimEnd('\\'), FileReadAttributes, ShareAll, IntPtr.Zero, OpenExisting,
                    BackupSemantics, IntPtr.Zero);
                if (h.IsInvalid) return failed;
                opened.Add(h);
                var final = FinalPath(h);
                if (final is null) return failed;
                roots.Add((dir, final.TrimEnd('\\')));
            }

            var table = Snapshot();
            if (table is null) return failed;
            var (buf, count) = table.Value;
            try
            {
                var ownHandle = opened[0].DangerousGetHandle().ToInt64();
                for (long i = 0; i < count; i++)
                {
                    long at = 16 + i * EntrySize;
                    if (Marshal.ReadIntPtr(buf, (int)at + 8).ToInt64() == self && Marshal.ReadIntPtr(buf, (int)at + 16).ToInt64() == ownHandle)
                    {
                        fileTypeIndex = (ushort)Marshal.ReadInt16(buf, (int)at + 30);
                        break;
                    }
                }
                if (fileTypeIndex == 0) return failed;

                var holders = new Dictionary<string, ProcessHold>(StringComparer.Ordinal);
                int nFile = 0, nOpened = 0, nDup = 0, nDisk = 0, nPath = 0;
                var types = new int[4]; var accesses = new Dictionary<uint, int>();
                var deadline = DateTime.UtcNow + Budget;
                for (long i = 0; i < count; i++)
                {
                    if ((i & 0xFF) == 0)
                    {
                        ct.ThrowIfCancellationRequested();
                        if (DateTime.UtcNow > deadline) return failed;
                    }
                    int at = (int)(16 + i * EntrySize);
                    if ((ushort)Marshal.ReadInt16(buf, at + 30) != fileTypeIndex) continue;
                    nFile++;
                    int pid = (int)Marshal.ReadIntPtr(buf, at + 8).ToInt64();
                    if (pid == self || pid <= 4) continue;
                    uint access = (uint)Marshal.ReadInt32(buf, at + 24);
                    // Access masks of synchronous pipe handles: querying them can block forever.
                    if (access is 0x0012019F or 0x001A019F or 0x00120189 or 0x00100000) continue;

                    if (!processes.TryGetValue(pid, out var proc))
                    {
                        proc = OpenProcess(ProcessDupHandle, false, pid);
                        if (proc.IsInvalid) { proc.Dispose(); proc = null; } // not the user's own process: not seen
                        processes[pid] = proc;
                    }
                    if (proc is null) continue;
                    nOpened++;

                    IntPtr value = Marshal.ReadIntPtr(buf, at + 16);
                    if (!DuplicateHandle(proc.DangerousGetHandle(), value, GetCurrentProcess(), out var dup, 0, false, DuplicateSameAccess))
                        continue;
                    nDup++;
                    using (dup)
                    {
                        uint ft = GetFileType(dup);
                        types[Math.Min(ft, 3u)]++;
                        if (ft is FileTypeChar or FileTypePipe) { accesses[access] = accesses.GetValueOrDefault(access) + 1; continue; } // pipes can block
                        nDisk++;
                        var path = FinalPath(dup);
                        if (path is null) continue;
                        nPath++;
                        foreach (var (original, exact) in roots)
                        {
                            if (holders.ContainsKey(original)) continue;
                            if (path.Equals(exact, StringComparison.OrdinalIgnoreCase)
                                || path.StartsWith(exact + "\\", StringComparison.OrdinalIgnoreCase))
                            {
                                string name = string.Empty;
                                try { using var p = Process.GetProcessById(pid); name = p.ProcessName; } catch { }
                                holders[original] = new ProcessHold(pid, name);
                            }
                        }
                    }
                }
                LastStats = $"total={count} fileType={fileTypeIndex} fileHandles={nFile} procOpened={nOpened} dup={nDup} disk={nDisk} path={nPath} types=[{string.Join(",", types)}] nonDiskAccess=[{string.Join(",", accesses.OrderByDescending(a => a.Value).Take(6).Select(a => a.Key.ToString("x") + ":" + a.Value))}] roots=[{string.Join(";", roots.Select(r => r.Exact))}]";
                return new RestartManagerInUseProbe.DirResult(true, holders);
            }
            finally { Marshal.FreeHGlobal(buf); }
        }
        finally
        {
            foreach (var h in opened) h.Dispose();
            foreach (var p in processes.Values) p?.Dispose();
        }
    }

    /// <summary>The system handle table: an unmanaged buffer (caller frees) and the number of entries.</summary>
    private static (IntPtr Buffer, long Count)? Snapshot()
    {
        long size = 4 << 20;
        for (int attempt = 0; attempt < 8; attempt++, size *= 2)
        {
            IntPtr buf = Marshal.AllocHGlobal((IntPtr)size);
            int status = NtQuerySystemInformation(SystemExtendedHandleInformation, buf, (uint)size, out _);
            if (status == 0) return (buf, Marshal.ReadIntPtr(buf, 0).ToInt64());
            Marshal.FreeHGlobal(buf);
            if (status != StatusInfoLengthMismatch) return null;
        }
        return null;
    }

    /// <summary>Final DOS path of an open handle without the <c>\\?\</c> prefix, or null.</summary>
    private static string? FinalPath(SafeFileHandle h)
    {
        var sb = new StringBuilder(1024);
        uint n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0);
        if (n > sb.Capacity) { sb = new StringBuilder((int)n + 1); n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0); }
        if (n == 0 || n > sb.Capacity) return null;
        var p = sb.ToString();
        if (p.StartsWith(@"\\?\UNC\", StringComparison.Ordinal)) return @"\\" + p.Substring(8);
        return p.StartsWith(@"\\?\", StringComparison.Ordinal) ? p.Substring(4) : p;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle file, StringBuilder path, uint length, uint flags);

    [DllImport("kernel32.dll")]
    private static extern uint GetFileType(SafeFileHandle file);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern SafeProcessHandle OpenProcess(uint access, bool inherit, int pid);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool DuplicateHandle(IntPtr sourceProcess, IntPtr sourceHandle, IntPtr targetProcess,
        out SafeFileHandle target, uint access, bool inherit, uint options);

    [DllImport("ntdll.dll")]
    private static extern int NtQuerySystemInformation(int infoClass, IntPtr info, uint length, out uint returnLength);
}

/// <summary>Diagnostics hook for tests.</summary>
public static class DirectoryHandleScannerDiagnostics
{
    public static string Last => OperatingSystem.IsWindows() ? DirectoryHandleScanner.LastStats : "n/a";
}
