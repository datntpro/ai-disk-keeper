using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using Microsoft.Win32.SafeHandles;

namespace DiskKeeperCore.Safety;

/// <summary>
/// The reparse-free real path of an input, plus whether it could be determined. <see cref="Path"/> is always
/// an absolute path to compare against the protected table; <see cref="CouldNotResolve"/> is true when the
/// path exists but its real location could not be read, which the guard treats as a denial (fail closed).
/// </summary>
public readonly record struct PathResolution(string Path, bool CouldNotResolve)
{
    /// <summary>A path that was resolved (or needed no resolution).</summary>
    public static PathResolution Of(string path) => new(path, false);

    /// <summary>An existing path whose real location could not be read: the guard must deny it.</summary>
    public static PathResolution Unresolvable(string path) => new(path, true);
}

/// <summary>
/// Resolves a path to its symlink/reparse-free form so the guard can check both the lexical and the
/// physical path. Implementations never write.
/// </summary>
public interface IPathResolver
{
    /// <summary>The resolved (reparse-free) absolute path, or the input itself when there is nothing to resolve.</summary>
    PathResolution Resolve(string path);
}

/// <summary>
/// A resolver that returns the lexically normalized input unchanged: it adds no symlink information. Used off
/// Windows and anywhere a test wants the pre-resolver behaviour. The live Windows resolver is
/// <see cref="Win32PathResolver"/>.
/// </summary>
public sealed class IdentityPathResolver : IPathResolver
{
    public static readonly IdentityPathResolver Instance = new();
    public PathResolution Resolve(string path) => PathResolution.Of(WindowsPath.Lexical(path));
}

/// <summary>
/// The real Windows resolver: it opens each existing path and reads its canonical location with
/// <c>GetFinalPathNameByHandle</c>, so junctions, mount points and symlinks are followed to the path they
/// really point at before the guard compares it against the protected table (issue #174, PLAN invariant on
/// protected-paths). It is read-only — the handle is opened with no access and <c>FILE_FLAG_BACKUP_SEMANTICS</c>
/// so a directory opens and no file data is read.
///
/// Three safety choices:
/// <list type="bullet">
/// <item>A path that does not exist (file/path not found) resolves to its lexical form: there is no real
/// target to masquerade as a protected path. Attributes that cannot be read for any other reason (access
/// denied, ...) fail closed.</item>
/// <item>A cloud placeholder (<c>FILE_ATTRIBUTE_RECALL_ON_OPEN</c> / <c>RECALL_ON_DATA_ACCESS</c> /
/// <c>OFFLINE</c>, e.g. OneDrive Files On-Demand) is NEVER opened, so scanning cannot pull its contents down
/// (PLAN Windows invariant 14). Its real location cannot be read without opening it, so it is
/// <see cref="PathResolution.Unresolvable"/> (fail closed, #213 L6).</item>
/// <item>A path that exists but cannot be opened or whose final path cannot be read fails closed
/// (<see cref="PathResolution.Unresolvable"/>): an unreadable reparse point must not be assumed safe.</item>
/// </list>
/// Off Windows it behaves like <see cref="IdentityPathResolver"/>.
/// shortcut: one handle is opened per checked path (the guard short-circuits hard lexical denials first, so
/// clearly-protected paths are never opened). If this shows up in scan profiles, resolve only when a path
/// component actually carries the reparse attribute.
/// </summary>
public sealed class Win32PathResolver : IPathResolver
{
    public static readonly Win32PathResolver Instance = new();

    public PathResolution Resolve(string path)
    {
        string lexical = WindowsPath.Lexical(path);
        if (!OperatingSystem.IsWindows()) return PathResolution.Of(lexical);
        return ResolveWindows(path, lexical);
    }

    [SupportedOSPlatform("windows")]
    private static PathResolution ResolveWindows(string path, string lexical)
    {
        uint attrs = GetFileAttributesW(path);
        if (attrs == INVALID_FILE_ATTRIBUTES)
        {
            // Only a genuinely absent path has nothing to resolve; any other error (access denied, ...)
            // means it may exist behind an unreadable reparse point: fail closed (#213 L6).
            int err = Marshal.GetLastWin32Error();
            return ClassifyMissing(err) ? PathResolution.Of(lexical) : PathResolution.Unresolvable(lexical);
        }

        if (IsCloudPlaceholder(attrs))
            return PathResolution.Unresolvable(lexical); // never open (would materialise it), and its target is unknown

        using SafeFileHandle handle = CreateFileW(
            path,
            0, // query only: no read/write access, so no content is read and no mtime changes
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
            IntPtr.Zero,
            OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS, // open a directory as well as a file; follow reparse points on the way
            IntPtr.Zero);

        if (handle.IsInvalid)
            return PathResolution.Unresolvable(lexical); // exists but unopenable: fail closed

        uint needed = GetFinalPathNameByHandleW(handle, null, 0, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
        if (needed == 0)
            return PathResolution.Unresolvable(lexical);

        var buffer = new char[needed];
        uint written = GetFinalPathNameByHandleW(handle, buffer, needed, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
        if (written == 0 || written >= needed)
            return PathResolution.Unresolvable(lexical);

        string real = StripExtendedLengthPrefix(new string(buffer, 0, (int)written));
        return PathResolution.Of(WindowsPath.Lexical(real));
    }

    /// <summary>True when a failed <c>GetFileAttributes</c> error code means the path simply does not exist.</summary>
    public static bool ClassifyMissing(int win32Error)
        => win32Error is ERROR_FILE_NOT_FOUND or ERROR_PATH_NOT_FOUND or ERROR_INVALID_NAME;

    /// <summary>True for a cloud placeholder (OneDrive Files On-Demand etc.): RECALL_ON_OPEN / RECALL_ON_DATA_ACCESS / OFFLINE.</summary>
    public static bool IsCloudPlaceholder(uint attrs)
        => (attrs & (FILE_ATTRIBUTE_RECALL_ON_OPEN | FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS | FILE_ATTRIBUTE_OFFLINE)) != 0;

    /// <summary><c>\\?\C:\x</c> → <c>C:\x</c>; <c>\\?\UNC\server\share</c> → <c>\\server\share</c>.</summary>
    public static string StripExtendedLengthPrefix(string path)
    {
        if (path.StartsWith(@"\\?\UNC\", StringComparison.Ordinal)) return @"\\" + path.Substring(8);
        if (path.StartsWith(@"\\?\", StringComparison.Ordinal)) return path.Substring(4);
        return path;
    }

    // MARK: Win32 interop

    private const int ERROR_FILE_NOT_FOUND = 2;
    private const int ERROR_PATH_NOT_FOUND = 3;
    private const int ERROR_INVALID_NAME = 123;
    private const uint INVALID_FILE_ATTRIBUTES = 0xFFFFFFFF;
    private const uint FILE_ATTRIBUTE_OFFLINE = 0x00001000;
    private const uint FILE_ATTRIBUTE_RECALL_ON_OPEN = 0x00040000;
    private const uint FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS = 0x00400000;

    private const uint FILE_SHARE_READ = 0x1;
    private const uint FILE_SHARE_WRITE = 0x2;
    private const uint FILE_SHARE_DELETE = 0x4;
    private const uint OPEN_EXISTING = 3;
    private const uint FILE_FLAG_BACKUP_SEMANTICS = 0x02000000;

    private const uint FILE_NAME_NORMALIZED = 0x0;
    private const uint VOLUME_NAME_DOS = 0x0;

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFileAttributesW(string lpFileName);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(
        string lpFileName,
        uint dwDesiredAccess,
        uint dwShareMode,
        IntPtr lpSecurityAttributes,
        uint dwCreationDisposition,
        uint dwFlagsAndAttributes,
        IntPtr hTemplateFile);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandleW(
        SafeFileHandle hFile,
        [Out] char[]? lpszFilePath,
        uint cchFilePath,
        uint dwFlags);
}
