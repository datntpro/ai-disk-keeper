using System.Runtime.InteropServices;

namespace DiskKeeperCore.FS;

/// <summary>Identity and link count of a file, used to deduplicate hardlinks within one sizing call.</summary>
public readonly record struct FileIdentity(ulong VolumeSerial, ulong FileIndex, int LinkCount)
{
    /// <summary>A file with more than one name on its volume.</summary>
    public bool IsHardlinked => LinkCount > 1;
}

/// <summary>
/// Metadata probes that need Win32. Read-only: opens handles with <c>FILE_READ_ATTRIBUTES</c> and
/// <c>FILE_FLAG_OPEN_REPARSE_POINT</c>, never reads file content, and never materializes a cloud
/// placeholder. Every call fails soft (returns null) so the sizer keeps working off apparent size when a
/// probe is unavailable (non-Windows host, permission error, odd volume).
/// </summary>
public interface IFileProbe
{
    /// <summary>Size on disk in bytes, or null when it cannot be determined (caller falls back to apparent size).</summary>
    long? AllocatedSize(string path);

    /// <summary>Volume + file id + link count, or null when unavailable (caller then counts the file once).</summary>
    FileIdentity? Identity(string path);
}

/// <summary>A probe that answers "unknown" to everything: the portable fallback used off Windows and in tests.</summary>
public sealed class NullFileProbe : IFileProbe
{
    public static readonly NullFileProbe Instance = new();
    public long? AllocatedSize(string path) => null;
    public FileIdentity? Identity(string path) => null;
}

/// <summary>Win32-backed probe. <see cref="Default"/> is the Windows probe on Windows and the null probe elsewhere.</summary>
public sealed class WindowsFileProbe : IFileProbe
{
    public static IFileProbe Default => OperatingSystem.IsWindows() ? new WindowsFileProbe() : NullFileProbe.Instance;

    public long? AllocatedSize(string path)
    {
        try
        {
            uint low = GetCompressedFileSizeW(path, out uint high);
            if (low == INVALID_FILE_SIZE && Marshal.GetLastWin32Error() != 0)
                return null;
            return (long)(((ulong)high << 32) | low);
        }
        catch
        {
            return null;
        }
    }

    public FileIdentity? Identity(string path)
    {
        SafeFileHandleLite? handle = null;
        try
        {
            handle = Open(path);
            if (handle is null || handle.IsInvalid)
                return null;
            if (!GetFileInformationByHandle(handle.DangerousGetHandle(), out BY_HANDLE_FILE_INFORMATION info))
                return null;
            ulong index = ((ulong)info.FileIndexHigh << 32) | info.FileIndexLow;
            return new FileIdentity(info.VolumeSerialNumber, index, (int)info.NumberOfLinks);
        }
        catch
        {
            return null;
        }
        finally
        {
            handle?.Dispose();
        }
    }

    private static SafeFileHandleLite? Open(string path)
    {
        // FILE_READ_ATTRIBUTES only: does not read data and does not trigger a cloud recall.
        IntPtr h = CreateFileW(
            path,
            FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
            IntPtr.Zero,
            OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
            IntPtr.Zero);
        if (h == INVALID_HANDLE_VALUE)
            return null;
        return new SafeFileHandleLite(h);
    }

    // MARK: Win32

    private const uint INVALID_FILE_SIZE = 0xFFFFFFFF;
    private static readonly IntPtr INVALID_HANDLE_VALUE = new(-1);
    private const uint FILE_READ_ATTRIBUTES = 0x0080;
    private const uint FILE_SHARE_READ = 0x1;
    private const uint FILE_SHARE_WRITE = 0x2;
    private const uint FILE_SHARE_DELETE = 0x4;
    private const uint OPEN_EXISTING = 3;
    private const uint FILE_FLAG_BACKUP_SEMANTICS = 0x02000000;
    private const uint FILE_FLAG_OPEN_REPARSE_POINT = 0x00200000;

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetCompressedFileSizeW(string lpFileName, out uint lpFileSizeHigh);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateFileW(
        string lpFileName, uint dwDesiredAccess, uint dwShareMode, IntPtr lpSecurityAttributes,
        uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(IntPtr hFile, out BY_HANDLE_FILE_INFORMATION lpFileInformation);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CloseHandle(IntPtr hObject);

    [StructLayout(LayoutKind.Sequential)]
    private struct BY_HANDLE_FILE_INFORMATION
    {
        public uint FileAttributes;
        public System.Runtime.InteropServices.ComTypes.FILETIME CreationTime;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastAccessTime;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWriteTime;
        public uint VolumeSerialNumber;
        public uint FileSizeHigh;
        public uint FileSizeLow;
        public uint NumberOfLinks;
        public uint FileIndexHigh;
        public uint FileIndexLow;
    }

    /// <summary>Minimal owning wrapper so the raw handle is always closed, even on an exception.</summary>
    private sealed class SafeFileHandleLite : IDisposable
    {
        private IntPtr _handle;
        public SafeFileHandleLite(IntPtr handle) => _handle = handle;
        public bool IsInvalid => _handle == IntPtr.Zero || _handle == INVALID_HANDLE_VALUE;
        public IntPtr DangerousGetHandle() => _handle;
        public void Dispose()
        {
            if (!IsInvalid) { CloseHandle(_handle); _handle = INVALID_HANDLE_VALUE; }
        }
    }
}
