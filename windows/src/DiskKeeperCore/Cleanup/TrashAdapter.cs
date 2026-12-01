using System.Runtime.InteropServices;
using System.Runtime.Versioning;

namespace DiskKeeperCore.Cleanup;

/// <summary>The result of trying to move one item to the Recycle Bin.</summary>
public readonly record struct TrashResult(bool Success, string? RecycledPath, string? Error, bool Unsupported)
{
    public static TrashResult Ok(string? recycledPath) => new(true, recycledPath, null, false);
    public static TrashResult Fail(string error) => new(false, null, error, false);
    public static readonly TrashResult NotSupported = new(false, null, "Recycle Bin is not available on this platform/volume.", true);
    /// <summary>The item cannot be recycled (removable/network volume, over quota); it is refused, never permanently deleted.</summary>
    public static TrashResult Refused(string reason) => new(false, null, reason, true);
}

/// <summary>
/// Pre-flight for the Recycle Bin (#214): only a fixed local drive has a bin that reliably accepts the item;
/// USB/removable, network and unknown volumes make the shell delete permanently, so they are refused up front.
/// The drive-type lookup is a seam so tests need no Windows.
/// </summary>
public static class RecycleBinPrecheck
{
    /// <summary>Null when the path may be recycled; otherwise a <see cref="TrashResult.Refused"/> with a clear reason.</summary>
    public static TrashResult? Evaluate(string path, Func<string, DriveType?> driveTypeOf, Func<string, string?> fileSystemOf)
    {
        if (string.IsNullOrEmpty(path) || (path.StartsWith(@"\\", StringComparison.Ordinal) && !path.StartsWith(@"\\?\", StringComparison.Ordinal)))
            return TrashResult.Refused("Network locations have no Recycle Bin, so this item was left alone instead of being deleted permanently.");
        if (path.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase))
            return TrashResult.Refused("Network locations have no Recycle Bin, so this item was left alone instead of being deleted permanently.");
        DriveType? type;
        try { type = driveTypeOf(path); } catch { type = null; }
        return type switch
        {
            DriveType.Fixed => EvaluateFileSystem(path, fileSystemOf),
            DriveType.Network => TrashResult.Refused("Network drives have no Recycle Bin, so this item was left alone instead of being deleted permanently."),
            DriveType.Removable => TrashResult.Refused("Removable drives have no Recycle Bin, so this item was left alone instead of being deleted permanently."),
            _ => TrashResult.Refused("Could not confirm this drive has a Recycle Bin, so this item was left alone instead of risking a permanent delete."),
        };
    }

    /// <summary>
    /// Only NTFS and ReFS give files a stable file ID, which the post-move identity check (#211) relies on. On
    /// FAT/exFAT the "file index" changes when an item moves into the bin, so a correct recycle would look like a
    /// swap. Decision: refuse up front on such volumes (documented, fail-closed) rather than weaken the check.
    /// </summary>
    private static TrashResult? EvaluateFileSystem(string path, Func<string, string?> fileSystemOf)
    {
        string? fs;
        try { fs = fileSystemOf(path); } catch { fs = null; }
        if (string.Equals(fs, "NTFS", StringComparison.OrdinalIgnoreCase) || string.Equals(fs, "ReFS", StringComparison.OrdinalIgnoreCase))
            return null;
        return TrashResult.Refused($"This drive uses {(string.IsNullOrEmpty(fs) ? "an unknown file system" : fs)}, which cannot prove an item is the one that was planned, so it was left alone.");
    }

    public static string? FileSystemOf(string path)
    {
        string? root = Path.GetPathRoot(path);
        if (string.IsNullOrEmpty(root)) return null;
        return new DriveInfo(root).DriveFormat;
    }

    public static DriveType? DriveTypeOf(string path)
    {
        string? root = Path.GetPathRoot(path);
        if (string.IsNullOrEmpty(root)) return null;
        return new DriveInfo(root).DriveType;
    }
}

/// <summary>
/// The decision logic of the delete sink, free of COM so it is unit-testable (#214). <c>PreDelete</c> cancels
/// the shell's delete unless the shell says it will recycle (<c>TSF_DELETE_RECYCLE_IF_POSSIBLE</c>): that flag
/// is absent exactly when the item would be permanently deleted (over quota, no bin). <c>PostDelete</c> only
/// reports success when the shell succeeded <b>and</b> returned the recycled item's path.
/// </summary>
public sealed class RecycleDeleteTracker
{
    public const uint TsfDeleteRecycleIfPossible = 0x80;
    public const int HrErrorCancelled = unchecked((int)0x800704C7);

    public bool WouldPermanentlyDelete { get; private set; }
    public bool Succeeded { get; private set; }
    public string? RecycledPath { get; private set; }

    public int PreDelete(uint flags)
    {
        if ((flags & TsfDeleteRecycleIfPossible) != 0) return 0;
        WouldPermanentlyDelete = true;
        return HrErrorCancelled; // cancel: never let the shell delete permanently
    }

    public void PostDelete(int hrDelete, string? recycledPath)
    {
        if (hrDelete < 0 || WouldPermanentlyDelete || string.IsNullOrEmpty(recycledPath)) return;
        Succeeded = true;
        RecycledPath = recycledPath;
    }

    /// <summary>
    /// Result when <c>PerformOperations</c> throws. After our own cancel the shell reports ERROR_CANCELLED as an
    /// exception; that must stay a clear refusal, not a generic failure (#214 review A).
    /// </summary>
    public TrashResult ToResultOnException(int hr, string message)
        => WouldPermanentlyDelete ? ToResult(aborted: true) : TrashResult.Fail($"IFileOperation failed (hr=0x{hr:X8}): {message}");

    /// <summary>The final result for the item, or a failure that never claims it was recycled.</summary>
    public TrashResult ToResult(bool aborted)
    {
        if (WouldPermanentlyDelete)
            return TrashResult.Refused("The Recycle Bin cannot hold this item (too large for its limit or no bin on this drive), so it was left alone instead of being deleted permanently.");
        if (aborted || !Succeeded)
            return TrashResult.Fail("the Recycle Bin operation did not confirm the item is in the bin.");
        return TrashResult.Ok(RecycledPath);
    }
}

/// <summary>
/// Moves one item to the Recycle Bin. Implementations never delete permanently. Tests inject a fake; the live
/// adapter is <see cref="RecycleBinTrashAdapter"/>. Port of the macOS <c>TrashAdapter</c> onto Windows.
/// </summary>
public interface ITrashAdapter
{
    /// <summary>Moves <paramref name="path"/> to the Recycle Bin. Returns where it landed when the shell reports it.</summary>
    TrashResult TrashToRecycleBin(string path);
}

/// <summary>
/// Live adapter built on the Shell <c>IFileOperation</c> COM API with <c>FOF_ALLOWUNDO</c> and
/// <c>FOFX_RECYCLEONDELETE</c>, so a removed item goes to the Recycle Bin and stays restorable (PLAN
/// invariant 8; task requirement 3). It never permanently deletes: <c>FOFX_RECYCLEONDELETE</c> forces recycle
/// semantics and <c>FOFX_EARLYFAILURE</c> makes the operation fail rather than fall back. The operation runs on
/// a dedicated STA thread (the Shell wants single-threaded apartment). The recycled location is captured from
/// the <c>PostDeleteItem</c> callback's newly-created item.
///
/// Safety (#214): before the call, <see cref="RecycleBinPrecheck"/> refuses removable, network and unknown
/// volumes; during the call, <see cref="RecycleDeleteTracker"/> cancels any item the shell would delete
/// permanently (no <c>TSF_DELETE_RECYCLE_IF_POSSIBLE</c>, e.g. over the bin's quota); afterwards success needs
/// the recycled item's path from the shell. Off Windows the adapter reports <see cref="TrashResult.NotSupported"/>.
/// </summary>
public sealed class RecycleBinTrashAdapter : ITrashAdapter
{
    public static readonly RecycleBinTrashAdapter Instance = new();

    public TrashResult TrashToRecycleBin(string path)
    {
        if (!OperatingSystem.IsWindows()) return TrashResult.NotSupported;
        if (RecycleBinPrecheck.Evaluate(path, RecycleBinPrecheck.DriveTypeOf, RecycleBinPrecheck.FileSystemOf) is { } refused) return refused;
        return TrashWindowsOnSta(path);
    }

    /// <summary>Runs the Shell operation on a dedicated STA thread (the Shell wants single-threaded apartment).</summary>
    [SupportedOSPlatform("windows")]
    private static TrashResult TrashWindowsOnSta(string path)
    {
        TrashResult result = TrashResult.Fail("the Recycle Bin operation did not run");
        var thread = new Thread(() =>
        {
            try { result = TrashWindows(path); }
            catch (Exception ex) { result = TrashResult.Fail(ex.Message); }
        });
        thread.IsBackground = true;
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        return result;
    }

    [SupportedOSPlatform("windows")]
    private static TrashResult TrashWindows(string path)
    {
        object? opObj = null;
        IFileOperation? op = null;
        uint cookie = 0;
        var sink = new DeleteSink();
        try
        {
            Type? type = Type.GetTypeFromCLSID(ClsidFileOperation);
            if (type is null) return TrashResult.Fail("FileOperation COM class is not registered.");
            opObj = Activator.CreateInstance(type);
            op = opObj as IFileOperation;
            if (op is null) return TrashResult.Fail("FileOperation does not implement IFileOperation.");

            op.SetOperationFlags(FofNoUi | FofAllowUndo | FofxRecycleOnDelete | FofxEarlyFailure);
            op.Advise(sink, out cookie);

            var iid = IidShellItem;
            int hr = SHCreateItemFromParsingName(path, IntPtr.Zero, ref iid, out IShellItem item);
            if (hr != 0 || item is null)
                return TrashResult.Fail($"could not resolve item (hr=0x{hr:X8}).");

            op.DeleteItem(item, null);
            op.PerformOperations();
            op.GetAnyOperationsAborted(out bool aborted);
            Marshal.ReleaseComObject(item);

            return sink.Tracker.ToResult(aborted);
        }
        catch (COMException ex)
        {
            return sink.Tracker.ToResultOnException(ex.HResult, ex.Message);
        }
        finally
        {
            try { if (op is not null && cookie != 0) op.Unadvise(cookie); } catch { /* best effort */ }
            if (op is not null) Marshal.ReleaseComObject(op);
            if (opObj is not null && !ReferenceEquals(opObj, op)) Marshal.ReleaseComObject(opObj);
        }
    }

    /// <summary>Captures the recycled copy's path from the delete callback and whether the delete reported success.</summary>
    [SupportedOSPlatform("windows")]
    private sealed class DeleteSink : IFileOperationProgressSink
    {
        public RecycleDeleteTracker Tracker { get; } = new();

        public int StartOperations() => 0;
        public int FinishOperations(int hrResult) => 0;
        public int PreRenameItem(uint f, IShellItem i, string n) => 0;
        public int PostRenameItem(uint f, IShellItem i, string n, int hr, IShellItem? c) => 0;
        public int PreMoveItem(uint f, IShellItem i, IShellItem d, string n) => 0;
        public int PostMoveItem(uint f, IShellItem i, IShellItem d, string n, int hr, IShellItem? c) => 0;
        public int PreCopyItem(uint f, IShellItem i, IShellItem d, string n) => 0;
        public int PostCopyItem(uint f, IShellItem i, IShellItem d, string n, int hr, IShellItem? c) => 0;
        public int PreDeleteItem(uint f, IShellItem i) => Tracker.PreDelete(f);

        public int PostDeleteItem(uint flags, IShellItem item, int hrDelete, IShellItem? newlyCreated)
        {
            string? path = null;
            if (hrDelete >= 0 && newlyCreated is not null)
            {
                try
                {
                    newlyCreated.GetDisplayName(SigdnFilesyspath, out IntPtr p);
                    if (p != IntPtr.Zero)
                    {
                        path = Marshal.PtrToStringUni(p);
                        Marshal.FreeCoTaskMem(p);
                    }
                }
                catch { /* no path means no confirmation: PostDelete then reports failure */ }
            }
            Tracker.PostDelete(hrDelete, path);
            return 0;
        }

        public int PreNewItem(uint f, IShellItem d, string n) => 0;
        public int PostNewItem(uint f, IShellItem d, string n, string t, uint a, int hr, IShellItem? c) => 0;
        public int UpdateProgress(uint total, uint soFar) => 0;
        public int ResetTimer() => 0;
        public int PauseTimer() => 0;
        public int ResumeTimer() => 0;
    }

    // MARK: Shell interop

    private static readonly Guid ClsidFileOperation = new("3ad05575-8857-4850-9277-11b85bdb8e09");
    private static Guid IidShellItem = new("43826d1e-e718-42ee-bc55-a1e261c37bfe");

    private const uint SigdnFilesyspath = 0x80058000;

    // FOF_* / FOFX_* operation flags.
    private const uint FofNoUi = 0x0004 /*SILENT*/ | 0x0010 /*NOCONFIRMATION*/ | 0x0400 /*NOERRORUI*/ | 0x0200 /*NOCONFIRMMKDIR*/;
    private const uint FofAllowUndo = 0x0040;
    private const uint FofxRecycleOnDelete = 0x00080000;
    private const uint FofxEarlyFailure = 0x00100000;

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = true)]
    private static extern int SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);

    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItem
    {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, out IntPtr ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }

    [ComImport, Guid("947aab5f-0a5c-4c13-b4d6-4bf7836fc9f8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFileOperation
    {
        void Advise(IFileOperationProgressSink pfops, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOperationFlags(uint dwOperationFlags);
        void SetProgressMessage(string pszMessage);
        void SetProgressDialog(IntPtr popd);
        void SetProperties(IntPtr pproparray);
        void SetOwnerWindow(uint hwndOwner);
        void ApplyPropertiesToItem(IShellItem psiItem);
        void ApplyPropertiesToItems(IntPtr punkItems);
        void RenameItem(IShellItem psiItem, string pszNewName, IFileOperationProgressSink? pfopsItem);
        void RenameItems(IntPtr pUnkItems, string pszNewName);
        void MoveItem(IShellItem psiItem, IShellItem psiDestinationFolder, string pszNewName, IFileOperationProgressSink? pfopsItem);
        void MoveItems(IntPtr punkItems, IShellItem psiDestinationFolder);
        void CopyItem(IShellItem psiItem, IShellItem psiDestinationFolder, string pszCopyName, IFileOperationProgressSink? pfopsItem);
        void CopyItems(IntPtr punkItems, IShellItem psiDestinationFolder);
        void DeleteItem(IShellItem psiItem, IFileOperationProgressSink? pfopsItem);
        void DeleteItems(IntPtr punkItems);
        void NewItem(IShellItem psiDestinationFolder, uint dwFileAttributes, string pszName, string pszTemplateName, IFileOperationProgressSink? pfopsItem);
        void PerformOperations();
        void GetAnyOperationsAborted(out bool pfAnyOperationsAborted);
    }

    [ComImport, Guid("04b0f1a7-9490-44bc-96e1-4296a31252e2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFileOperationProgressSink
    {
        [PreserveSig] int StartOperations();
        [PreserveSig] int FinishOperations(int hrResult);
        [PreserveSig] int PreRenameItem(uint dwFlags, IShellItem psiItem, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName);
        [PreserveSig] int PostRenameItem(uint dwFlags, IShellItem psiItem, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName, int hrRename, IShellItem? psiNewlyCreated);
        [PreserveSig] int PreMoveItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName);
        [PreserveSig] int PostMoveItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName, int hrMove, IShellItem? psiNewlyCreated);
        [PreserveSig] int PreCopyItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName);
        [PreserveSig] int PostCopyItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName, int hrCopy, IShellItem? psiNewlyCreated);
        [PreserveSig] int PreDeleteItem(uint dwFlags, IShellItem psiItem);
        [PreserveSig] int PostDeleteItem(uint dwFlags, IShellItem psiItem, int hrDelete, IShellItem? psiNewlyCreated);
        [PreserveSig] int PreNewItem(uint dwFlags, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName);
        [PreserveSig] int PostNewItem(uint dwFlags, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName, [MarshalAs(UnmanagedType.LPWStr)] string pszTemplateName, uint dwFileAttributes, int hrNew, IShellItem? psiNewItem);
        [PreserveSig] int UpdateProgress(uint iWorkTotal, uint iWorkSoFar);
        [PreserveSig] int ResetTimer();
        [PreserveSig] int PauseTimer();
        [PreserveSig] int ResumeTimer();
    }
}
