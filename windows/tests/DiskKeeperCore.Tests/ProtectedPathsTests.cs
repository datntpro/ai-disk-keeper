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
        public FakeResolver(Dictionary<string, string> map) => _map = map;
        public string Resolve(string path) => _map.TryGetValue(path, out var v) ? v : WindowsPath.Lexical(path);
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
}
