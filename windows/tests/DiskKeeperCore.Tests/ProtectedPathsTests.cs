using DiskKeeperCore.Safety;
using Xunit;

namespace DiskKeeperCore.Tests;

public class ProtectedPathsTests
{
    private const string Home = @"C:\Users\dat";
    private const string Temp = @"C:\Users\dat\AppData\Local\Temp";

    private static ProtectedPaths Guard(IEnumerable<string>? extra = null, IPathResolver? resolver = null)
        => new(WindowsEnvironment.FromProfile(Home, Temp), extra, resolver);

    private sealed class FakeResolver : IPathResolver
    {
        private readonly Dictionary<string, string> _map;
        private readonly HashSet<string> _unresolvable;
        public FakeResolver(Dictionary<string, string> map, HashSet<string>? unresolvable = null)
        {
            _map = map;
            _unresolvable = unresolvable ?? new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        }
        public PathResolution Resolve(string path)
            => _unresolvable.Contains(path)
                ? PathResolution.Unresolvable(WindowsPath.Lexical(path))
                : PathResolution.Of(_map.TryGetValue(path, out var v) ? v : WindowsPath.Lexical(path));
    }

    private static void AssertDenied(ProtectedPaths g, string path, DenialReason reason)
    {
        var v = g.Check(path);
        Assert.False(v.IsAllowed, $"expected {path} denied");
        Assert.Equal(reason, v.Denial!.Reason);
    }

    private static void AssertAllowed(ProtectedPaths g, string path)
        => Assert.True(g.Check(path).IsAllowed, $"expected {path} allowed");

    [Theory]
    [InlineData(@"C:\Users\dat\.ssh\id_rsa")]
    [InlineData(@"C:\Users\dat\.aws\credentials")]
    [InlineData(@"C:\Users\dat\.docker\config.json")]
    [InlineData(@"C:\Users\dat\.claude\settings.json")]
    [InlineData(@"C:\Users\dat\.gitconfig")]
    public void BlocksCredentialAndConfig(string path)
        => AssertDenied(Guard(), path, DenialReason.ProtectedPath);

    [Theory]
    [InlineData(@"C:\Users\dat\AppData\Roaming\Microsoft\Credentials\x")]
    [InlineData(@"C:\Users\dat\AppData\Roaming\Microsoft\Vault")]
    [InlineData(@"C:\Users\dat\AppData\Local\Microsoft\Protect\key")]
    public void BlocksWindowsCredentialStores(string path)
        => AssertDenied(Guard(), path, DenialReason.ProtectedPath);

    [Theory]
    [InlineData(@"C:\Users\dat\project\.env")]
    [InlineData(@"C:\Users\dat\project\server.pem")]
    [InlineData(@"C:\Users\dat\repo\.git")]
    [InlineData(@"C:\Users\dat\keys\id_ed25519")]
    public void BlocksProtectedBasenames(string path)
        => AssertDenied(Guard(), path, DenialReason.ProtectedName);

    [Theory]
    [InlineData(@"C:\Windows\System32\drivers")]
    [InlineData(@"C:\Program Files\App\x")]
    [InlineData(@"C:\ProgramData\stuff")]
    public void BlocksSystemLocations(string path)
        => AssertDenied(Guard(), path, DenialReason.SystemLocation);

    [Theory]
    [InlineData(@"D:\data\stuff")]
    [InlineData(@"C:\Users\other\file.txt")]
    public void BlocksOutsideAllowedRoots(string path)
        => AssertDenied(Guard(), path, DenialReason.OutsideAllowedRoots);

    [Fact]
    public void BlocksParentTraversal()
        => AssertDenied(Guard(), @"C:\Users\dat\..\other", DenialReason.ParentTraversal);

    [Fact]
    public void BlocksInvalidPath()
        => AssertDenied(Guard(), "not-absolute", DenialReason.InvalidPath);

    [Fact]
    public void AllowedRootItselfIsContainer()
        => AssertDenied(Guard(), Home, DenialReason.ProtectedLocation);

    [Fact]
    public void KnownFolderIsContainerButChildrenAllowed()
    {
        var g = Guard();
        AssertDenied(g, @"C:\Users\dat\Documents", DenialReason.ProtectedLocation);
        AssertAllowed(g, @"C:\Users\dat\Documents\report.txt");
    }

    [Fact]
    public void AncestorOfProtectedIsContainer_SiblingAllowed()
    {
        var g = Guard();
        AssertDenied(g, @"C:\Users\dat\.docker", DenialReason.ContainsProtectedPath);
        AssertAllowed(g, @"C:\Users\dat\.docker\daemon.json");
    }

    [Theory]
    [InlineData(@"C:\Users\dat\.claude\projects\proj\session.jsonl")]
    [InlineData(@"C:\Users\dat\.claude\todos")]
    [InlineData(@"C:\Users\dat\AppData\Roaming\Cursor\Cache\x")]
    public void AllowsCleanableData(string path)
        => AssertAllowed(Guard(), path);

    [Fact]
    public void DeniesViaResolvedSymlink()
    {
        var g = Guard(resolver: new FakeResolver(new Dictionary<string, string>
        {
            [@"C:\Users\dat\link"] = @"C:\Users\dat\.ssh\id_rsa",
        }));
        var v = g.Check(@"C:\Users\dat\link");
        Assert.False(v.IsAllowed);
        Assert.Equal(DenialReason.ProtectedPath, v.Denial!.Reason);
        Assert.True(v.Denial.ViaSymlink);
    }

    [Fact]
    public void AdditionalPatternsProtect()
    {
        var g = Guard(extra: new[] { @"C:\Users\dat\myapp\secrets" });
        AssertDenied(g, @"C:\Users\dat\myapp\secrets\token", DenialReason.ProtectedPath);
    }

    [Fact]
    public void RejectsTooShallowRoot()
        => Assert.Throws<ProtectedPathsException>(() =>
            new ProtectedPaths(WindowsEnvironment.FromProfile(@"C:\", @"C:\Temp")));

    [Fact]
    public void RejectsOverbroadAdditionalPattern()
        => Assert.Throws<ProtectedPathsException>(() => Guard(extra: new[] { @"C:\Users\dat\**" }));

    [Fact]
    public void Existing_path_that_cannot_be_resolved_is_denied_fail_closed()
    {
        var g = Guard(resolver: new FakeResolver(
            new Dictionary<string, string>(),
            new HashSet<string>(StringComparer.OrdinalIgnoreCase) { @"C:\Users\dat\project\cache" }));
        AssertDenied(g, @"C:\Users\dat\project\cache", DenialReason.Unresolvable);
    }

    [Fact]
    public void Identity_resolver_adds_no_symlink_information()
    {
        var g = Guard(resolver: IdentityPathResolver.Instance);
        // A plain, non-reparse path under the profile that matches nothing is allowed.
        AssertAllowed(g, @"C:\Users\dat\project\build");
    }

    /// <summary>
    /// End to end on a REAL junction built on the windows-latest runner: a directory junction points into the
    /// protected <c>.ssh</c> folder. The lexical path of a file reached through the junction is NOT protected,
    /// so only the real reparse resolver (<see cref="Win32PathResolver"/>, GetFinalPathNameByHandle) can catch
    /// it. This proves the guard is not fooled by a junction hiding a credential file.
    /// </summary>
    [WindowsOnlyFact]
    public void Real_junction_into_dotssh_is_denied_via_resolved_path()
    {
        string baseDir = Path.Combine(Path.GetTempPath(), "adk-junc-" + Guid.NewGuid().ToString("N"));
        string home = Path.Combine(baseDir, "home");
        string temp = Path.Combine(home, "AppData", "Local", "Temp");
        string ssh = Path.Combine(home, ".ssh");
        string link = Path.Combine(home, "linkdir");
        try
        {
            Directory.CreateDirectory(temp);
            Directory.CreateDirectory(ssh);
            // "config" is NOT a protected basename, so a lexical check of linkdir\config passes; only resolving
            // the junction to <home>\.ssh\config reveals it sits under a protected directory. This isolates the
            // resolver as the thing doing the catching (unlike, say, id_rsa, which the basename rule denies lexically).
            File.WriteAllText(Path.Combine(ssh, "config"), "Host example");
            MakeJunction(link, ssh);

            var g = new ProtectedPaths(WindowsEnvironment.FromProfile(home, temp), resolver: Win32PathResolver.Instance);

            // Through the junction the file's real path is <home>\.ssh\config -> protected.
            var viaJunction = g.Check(Path.Combine(link, "config"));
            Assert.False(viaJunction.IsAllowed);
            Assert.True(viaJunction.Denial!.ViaSymlink);

            // The junction directory itself resolves to .ssh -> protected too.
            Assert.False(g.Check(link).IsAllowed);

            // A sibling real folder with no reparse resolves to itself and is allowed.
            string plain = Path.Combine(home, "plainproj");
            Directory.CreateDirectory(plain);
            Assert.True(g.Check(Path.Combine(plain, "notes.txt")).IsAllowed);
        }
        finally
        {
            try { Directory.Delete(baseDir, recursive: true); } catch { /* best effort */ }
        }
    }

    /// <summary>
    /// Same catch as the junction case but through a real file symlink into <c>.ssh</c>: the lexical name
    /// <c>linkfile</c> is not protected, only resolving the symlink to <c>&lt;home&gt;\.ssh\config</c> reveals it.
    /// File symlinks need SeCreateSymbolicLinkPrivilege (admin) or Developer Mode, which the CI runner may lack,
    /// so a creation failure skips gracefully instead of failing the build.
    /// </summary>
    [WindowsOnlyFact]
    public void Real_symlink_into_dotssh_is_denied_via_resolved_path()
    {
        string baseDir = Path.Combine(Path.GetTempPath(), "adk-sym-" + Guid.NewGuid().ToString("N"));
        string home = Path.Combine(baseDir, "home");
        string temp = Path.Combine(home, "AppData", "Local", "Temp");
        string ssh = Path.Combine(home, ".ssh");
        string secret = Path.Combine(ssh, "config");
        string link = Path.Combine(home, "linkfile");
        try
        {
            Directory.CreateDirectory(temp);
            Directory.CreateDirectory(ssh);
            File.WriteAllText(secret, "Host example");

            var mk = DiskKeeperCore.Git.DefaultProcessRunner.Instance.Run(
                "cmd.exe", new[] { "/c", "mklink", link, secret }, null, null, TimeSpan.FromSeconds(30), default);
            if (!mk.Succeeded || !File.Exists(link)) return; // no privilege: skip, do not fail CI

            var g = new ProtectedPaths(WindowsEnvironment.FromProfile(home, temp), resolver: Win32PathResolver.Instance);

            // The symlink's real path is <home>\.ssh\config -> protected; only the resolver catches it.
            var viaSymlink = g.Check(link);
            Assert.False(viaSymlink.IsAllowed);
            Assert.True(viaSymlink.Denial!.ViaSymlink);
        }
        finally
        {
            try { Directory.Delete(baseDir, recursive: true); } catch { /* best effort */ }
        }
    }

    private static void MakeJunction(string link, string target)
    {
        // Junctions need no privilege (unlike symlinks), so this works on the unelevated CI runner.
        var result = DiskKeeperCore.Git.DefaultProcessRunner.Instance.Run(
            "cmd.exe", new[] { "/c", "mklink", "/J", link, target }, null, null, TimeSpan.FromSeconds(30), default);
        Assert.True(result.Succeeded, $"mklink /J failed: {result.Stderr}{result.Stdout}");
        Assert.True(Directory.Exists(link), "junction was not created");
    }
}
