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
}
