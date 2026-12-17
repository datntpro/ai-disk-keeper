using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>
/// A <see cref="FactAttribute"/> that is skipped off Windows. Used for tests that need NTFS-style absolute
/// paths and Win32 behaviour (the protected-path roots, the full scan over a fake %USERPROFILE%). They run
/// for real on the <c>windows-latest</c> CI job.
/// </summary>
public sealed class WindowsOnlyFactAttribute : FactAttribute
{
    public WindowsOnlyFactAttribute()
    {
        if (!OperatingSystem.IsWindows())
            Skip = "Windows-only: requires NTFS-style absolute paths and Win32 file sizing.";
    }
}

/// <summary>A <see cref="TheoryAttribute"/> that is skipped off Windows (see <see cref="WindowsOnlyFactAttribute"/>).</summary>
public sealed class WindowsOnlyTheoryAttribute : TheoryAttribute
{
    public WindowsOnlyTheoryAttribute()
    {
        if (!OperatingSystem.IsWindows())
            Skip = "Windows-only: requires NTFS-style absolute paths and Win32 behaviour.";
    }
}
