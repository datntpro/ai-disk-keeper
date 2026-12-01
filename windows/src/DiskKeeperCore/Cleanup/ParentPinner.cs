using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace DiskKeeperCore.Cleanup;

/// <summary>
/// A held handle on an item's parent directory. While it is open the parent cannot be renamed, deleted or
/// replaced by a junction (it is opened without <c>FILE_SHARE_DELETE</c>), which closes the parent-swap TOCTOU
/// between validation and the move (#211; port of the macOS M1 / #162 parent pin). <see cref="Identity"/> is the
/// parent's <c>(VolumeSerial, FileIndex)</c>, or null when the volume does not report one.
/// </summary>
public sealed class ParentPin : IDisposable
{
    private readonly IDisposable? _handle;
    private readonly Func<string?>? _currentPath;
    public ItemFingerprint Fingerprint { get; }

    public ParentPin(ItemFingerprint fingerprint, IDisposable? handle = null, Func<string?>? currentPath = null)
    {
        Fingerprint = fingerprint;
        _handle = handle;
        _currentPath = currentPath;
    }

    /// <summary>
    /// Where the pinned directory lives right now (final path of the held handle), or null when unknown. A
    /// held handle blocks renaming the parent itself but NOT an ancestor, so just before the move the engine
    /// compares this with the expected parent path to catch a renamed/replaced grandparent.
    /// </summary>
    /// <summary>True when this pin can report its path (the Win32 pin). A pin that can but returns null is unverifiable: fail closed.</summary>
    public bool CanVerifyPath => _currentPath is not null;

    public string? CurrentPath()
    {
        try { return _currentPath?.Invoke(); } catch { return null; }
    }

    public void Dispose() => _handle?.Dispose();
}

/// <summary>Pins a parent directory. Returns null when it cannot be pinned (missing, a reparse point, access denied): the caller fails closed.</summary>
public interface IParentPinner
{
    ParentPin? Pin(string parentPath);
}

/// <summary>Off-Windows / portable fallback: pins nothing and reports no identity (so no identity comparison is possible).</summary>
public sealed class NullParentPinner : IParentPinner
{
    public static readonly NullParentPinner Instance = new();
    public ParentPin? Pin(string parentPath) => new(ItemFingerprint.OfKind(ItemKind.Directory));
}

/// <summary>Win32 pinner: <c>CreateFileW(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT)</c>, share read+write only.</summary>
public sealed class WindowsParentPinner : IParentPinner
{
    public static IParentPinner Default => OperatingSystem.IsWindows() ? new WindowsParentPinner() : NullParentPinner.Instance;

    public ParentPin? Pin(string parentPath)
    {
        if (!OperatingSystem.IsWindows()) return NullParentPinner.Instance.Pin(parentPath);
        SafeFileHandle h;
        try
        {
            h = CreateFileW(parentPath, FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero,
                OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, IntPtr.Zero);
        }
        catch { return null; }
        if (h.IsInvalid) { h.Dispose(); return null; }

        if (!GetFileInformationByHandle(h, out var info)
            || (info.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0
            || (info.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0)
        {
            h.Dispose();
            return null; // a link/placeholder or non-directory is never an acceptable parent
        }
        ulong index = ((ulong)info.FileIndexHigh << 32) | info.FileIndexLow;
        return new ParentPin(new ItemFingerprint(ItemKind.Directory, info.VolumeSerialNumber, index, true), h,
            () => OperatingSystem.IsWindows() ? FinalPath(h) : null);
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    private static string? FinalPath(SafeFileHandle h)
    {
        var sb = new System.Text.StringBuilder(1024);
        uint n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0);
        if (n == 0 || n >= sb.Capacity) return null;
        string p = sb.ToString();
        if (p.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase)) return @"\\" + p.Substring(8);
        if (p.StartsWith(@"\\?\", StringComparison.Ordinal)) return p.Substring(4);
        return p;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle hFile, System.Text.StringBuilder lpszFilePath, uint cchFilePath, uint dwFlags);

    // Data access (list) is required: a handle opened with attribute-only access does not take part in
    // share-mode checks, so it would not stop the parent being renamed or deleted.
    private const uint FILE_LIST_DIRECTORY = 0x0001;
    private const uint FILE_READ_ATTRIBUTES = 0x0080;
    private const uint FILE_SHARE_READ = 0x1;
    private const uint FILE_SHARE_WRITE = 0x2;
    private const uint OPEN_EXISTING = 3;
    private const uint FILE_FLAG_BACKUP_SEMANTICS = 0x02000000;
    private const uint FILE_FLAG_OPEN_REPARSE_POINT = 0x00200000;
    private const uint FILE_ATTRIBUTE_DIRECTORY = 0x10;
    private const uint FILE_ATTRIBUTE_REPARSE_POINT = 0x400;

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(
        string lpFileName, uint dwDesiredAccess, uint dwShareMode, IntPtr lpSecurityAttributes,
        uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle hFile, out BY_HANDLE_FILE_INFORMATION info);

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
}
