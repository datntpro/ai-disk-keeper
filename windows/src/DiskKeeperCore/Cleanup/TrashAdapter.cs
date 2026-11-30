using System.Runtime.InteropServices;
using System.Runtime.Versioning;

namespace DiskKeeperCore.Cleanup;

/// <summary>The result of trying to move one item to the Recycle Bin.</summary>
public readonly record struct TrashResult(bool Success, string? RecycledPath, string? Error, bool Unsupported)
{
    public static TrashResult Ok(string? recycledPath) => new(true, recycledPath, null, false);
    public static TrashResult Fail(string error) => new(false, null, error, false);
    public static readonly TrashResult NotSupported = new(false, null, "Recycle Bin is not available on this platform/volume.", true);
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
/// shortcut: a volume with no Recycle Bin (some network/removable volumes) is not probed here; the forced
/// recycle flags make such a delete fail rather than become permanent, and the engine reports it as failed.
/// A volume-support precheck with a second confirmation belongs with the Settings/UI work (PLAN §7). Off
/// Windows the adapter reports <see cref="TrashResult.NotSupported"/>.
/// </summary>
public sealed class RecycleBinTrashAdapter : ITrashAdapter
{
    public static readonly RecycleBinTrashAdapter Instance = new();

    public TrashResult TrashToRecycleBin(string path)
    {
        if (!OperatingSystem.IsWindows()) return TrashResult.NotSupported;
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

            if (aborted || !sink.Succeeded)
                return TrashResult.Fail("the Recycle Bin operation was aborted or failed.");
            return TrashResult.Ok(sink.RecycledPath);
        }
        catch (COMException ex)
        {
            return TrashResult.Fail($"IFileOperation failed (hr=0x{ex.HResult:X8}): {ex.Message}");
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
        public string? RecycledPath { get; private set; }
        public bool Succeeded { get; private set; }

        public int StartOperations() => 0;
        public int FinishOperations(int hrResult) => 0;
        public int PreRenameItem(uint f, IShellItem i, string n) => 0;
        public int PostRenameItem(uint f, IShellItem i, string n, int hr, IShellItem? c) => 0;
        public int PreMoveItem(uint f, IShellItem i, IShellItem d, string n) => 0;
        public int PostMoveItem(uint f, IShellItem i, IShellItem d, string n, int hr, IShellItem? c) => 0;
        public int PreCopyItem(uint f, IShellItem i, IShellItem d, string n) => 0;
        public int PostCopyItem(uint f, IShellItem i, IShellItem d, string n, int hr, IShellItem? c) => 0;
        public int PreDeleteItem(uint f, IShellItem i) => 0;

        public int PostDeleteItem(uint flags, IShellItem item, int hrDelete, IShellItem? newlyCreated)
        {
            if (hrDelete >= 0)
            {
                Succeeded = true;
                if (newlyCreated is not null)
                {
                    try
                    {
                        newlyCreated.GetDisplayName(SigdnFilesyspath, out IntPtr p);
                        if (p != IntPtr.Zero)
                        {
                            RecycledPath = Marshal.PtrToStringUni(p);
                            Marshal.FreeCoTaskMem(p);
                        }
                    }
                    catch { /* path is best effort: success does not depend on it */ }
                }
            }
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
