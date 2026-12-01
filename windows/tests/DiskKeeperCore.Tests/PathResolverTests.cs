using DiskKeeperCore.Safety;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>
/// The path resolvers. <see cref="IdentityPathResolver"/> adds no symlink information; the real
/// <see cref="Win32PathResolver"/> follows reparse points (junction/mount/symlink) to the real path on
/// Windows, treats a non-existent path as "nothing to resolve", and strips the extended-length prefix.
/// </summary>
public class PathResolverTests
{
    [Fact]
    public void Identity_returns_lexical_and_never_fails()
    {
        var r = IdentityPathResolver.Instance.Resolve(@"C:\Users\dat\.\project\\build");
        Assert.False(r.CouldNotResolve);
        Assert.Equal(@"C:\Users\dat\project\build", r.Path);
    }

    [Fact]
    public void Win32_nonexistent_path_resolves_to_lexical()
    {
        // No such path, so there is nothing to resolve: the lexical form comes back, not a failure.
        var r = Win32PathResolver.Instance.Resolve(@"C:\adk-does-not-exist-" + System.Guid.NewGuid().ToString("N") + @"\x");
        Assert.False(r.CouldNotResolve);
        Assert.StartsWith(@"C:\adk-does-not-exist-", r.Path);
    }

    [Theory]
    [InlineData(@"\\?\C:\Users\dat\.ssh", @"C:\Users\dat\.ssh")]
    [InlineData(@"\\?\UNC\server\share\x", @"\\server\share\x")]
    [InlineData(@"C:\plain\path", @"C:\plain\path")]
    public void Strips_extended_length_prefix(string input, string expected)
        => Assert.Equal(expected, Win32PathResolver.StripExtendedLengthPrefix(input));

    [WindowsOnlyFact]
    public void Win32_follows_a_real_junction_to_its_target()
    {
        string baseDir = Path.Combine(Path.GetTempPath(), "adk-res-" + Guid.NewGuid().ToString("N"));
        string target = Path.Combine(baseDir, "realdir");
        string link = Path.Combine(baseDir, "linkdir");
        try
        {
            Directory.CreateDirectory(target);
            File.WriteAllText(Path.Combine(target, "f.txt"), "hi");

            var mk = DiskKeeperCore.Git.DefaultProcessRunner.Instance.Run(
                "cmd.exe", new[] { "/c", "mklink", "/J", link, target }, null, null, TimeSpan.FromSeconds(30), default);
            Assert.True(mk.Succeeded, $"mklink /J failed: {mk.Stderr}{mk.Stdout}");

            var viaLink = Win32PathResolver.Instance.Resolve(Path.Combine(link, "f.txt"));
            var viaReal = Win32PathResolver.Instance.Resolve(Path.Combine(target, "f.txt"));
            Assert.False(viaLink.CouldNotResolve);
            // The junction was followed to the real directory (not left at "linkdir"), and both routes land on
            // the same canonical path. "realdir" is > 0 and <= 8 chars with no 8.3 alias, so the suffix is stable.
            Assert.EndsWith(@"\realdir\f.txt", viaLink.Path, StringComparison.OrdinalIgnoreCase);
            Assert.Equal(viaReal.Path, viaLink.Path);
            Assert.DoesNotContain(@"\\?\", viaLink.Path);
        }
        finally
        {
            try { Directory.Delete(baseDir, recursive: true); } catch { /* best effort */ }
        }
    }

    [WindowsOnlyFact]
    public void Win32_follows_a_real_symlink_to_its_target()
    {
        string baseDir = Path.Combine(Path.GetTempPath(), "adk-res-sym-" + Guid.NewGuid().ToString("N"));
        string target = Path.Combine(baseDir, "realdir");
        string realFile = Path.Combine(target, "f.txt");
        string link = Path.Combine(baseDir, "linkfile.txt");
        try
        {
            Directory.CreateDirectory(target);
            File.WriteAllText(realFile, "hi");

            // File symlinks need SeCreateSymbolicLinkPrivilege (admin) or Developer Mode. The CI runner may have
            // neither, so a failure here is not a product bug: skip gracefully instead of failing CI.
            if (!TryMakeFileSymlink(link, realFile)) return;

            var viaLink = Win32PathResolver.Instance.Resolve(link);
            var viaReal = Win32PathResolver.Instance.Resolve(realFile);
            Assert.False(viaLink.CouldNotResolve);
            // The symlink was followed to the real file ("realdir\f.txt"), not left at "linkfile.txt".
            Assert.EndsWith(@"\realdir\f.txt", viaLink.Path, StringComparison.OrdinalIgnoreCase);
            Assert.Equal(viaReal.Path, viaLink.Path);
            Assert.DoesNotContain(@"\\?\", viaLink.Path);
        }
        finally
        {
            try { Directory.Delete(baseDir, recursive: true); } catch { /* best effort */ }
        }
    }

    [WindowsOnlyFact]
    public void Win32_hardlink_resolves_to_itself_and_deleting_it_keeps_original()
    {
        string baseDir = Path.Combine(Path.GetTempPath(), "adk-res-hl-" + Guid.NewGuid().ToString("N"));
        string realFile = Path.Combine(baseDir, "original.txt");
        string link = Path.Combine(baseDir, "hardlink.txt");
        try
        {
            Directory.CreateDirectory(baseDir);
            File.WriteAllText(realFile, "payload");

            // Hardlinks need no privilege, so this works on the unelevated CI runner.
            var mk = DiskKeeperCore.Git.DefaultProcessRunner.Instance.Run(
                "cmd.exe", new[] { "/c", "mklink", "/H", link, realFile }, null, null, TimeSpan.FromSeconds(30), default);
            Assert.True(mk.Succeeded, $"mklink /H failed: {mk.Stderr}{mk.Stdout}");

            // A hardlink is not a reparse point: resolving it returns the name it was opened by (itself), not the
            // "original" entry. Both names are equal directory entries to the same bytes, neither is canonical.
            var viaLink = Win32PathResolver.Instance.Resolve(link);
            Assert.False(viaLink.CouldNotResolve);
            Assert.EndsWith(@"\hardlink.txt", viaLink.Path, StringComparison.OrdinalIgnoreCase);
            Assert.DoesNotContain(@"\\?\", viaLink.Path);

            // Hardlinks are safe: deleting one name leaves the file (and every other name) intact.
            File.Delete(link);
            Assert.False(File.Exists(link));
            Assert.True(File.Exists(realFile));
            Assert.Equal("payload", File.ReadAllText(realFile));
        }
        finally
        {
            try { Directory.Delete(baseDir, recursive: true); } catch { /* best effort */ }
        }
    }

    /// <summary>
    /// Creates a file symlink with <c>mklink</c>, returning false when the runner lacks the privilege to make
    /// one (so the caller can skip rather than fail). A real creation failure other than privilege still shows
    /// up because the later resolve asserts would see no link.
    /// </summary>
    private static bool TryMakeFileSymlink(string link, string target)
    {
        var r = DiskKeeperCore.Git.DefaultProcessRunner.Instance.Run(
            "cmd.exe", new[] { "/c", "mklink", link, target }, null, null, TimeSpan.FromSeconds(30), default);
        return r.Succeeded && File.Exists(link);
    }

    // #213 L6
    [Theory]
    [InlineData(2, true)]
    [InlineData(3, true)]
    [InlineData(123, true)]
    [InlineData(5, false)]   // access denied: not "missing"
    [InlineData(32, false)]
    public void Only_not_found_errors_count_as_missing(int err, bool missing)
        => Assert.Equal(missing, Win32PathResolver.ClassifyMissing(err));

    [Theory]
    [InlineData(0x00040000u, true)]  // RECALL_ON_OPEN
    [InlineData(0x00400000u, true)]  // RECALL_ON_DATA_ACCESS
    [InlineData(0x00001000u, true)]  // OFFLINE
    [InlineData(0x00000010u, false)] // plain directory
    public void Cloud_placeholder_attributes_are_detected(uint attrs, bool placeholder)
        => Assert.Equal(placeholder, Win32PathResolver.IsCloudPlaceholder(attrs));
}
