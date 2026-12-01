using DiskKeeperCore.Safety;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>
/// Regression for issue #176: a profile path containing glob metacharacters ('[', ']', '*', '?') must not
/// be read as a glob when the protected-path gate matches anchored rules. Before the fix a home like
/// <c>C:\Users\da[t]</c> made the rule component <c>da[t]</c> a glob class, so anchored credential rules
/// (<c>~/.aws</c>, <c>~/.ssh</c>, ...) failed to match and the secret under that home was left UNPROTECTED.
/// These run on Linux net8.0 (<see cref="ProtectedPaths"/> is pure core) and are the attack test for the fix.
/// </summary>
public class ProtectedPathsGlobHomeTests
{
    private static ProtectedPaths GuardForHome(string home)
    {
        string temp = home + @"\AppData\Local\Temp";
        return new ProtectedPaths(WindowsEnvironment.FromProfile(home, temp));
    }

    // Home names carrying glob metacharacters. The '[' / ']' names are the real-world case (NTFS allows
    // them); '*' and '?' are included to prove the escape is fail-closed for every metacharacter.
    public static TheoryData<string> MetacharHomes() => new()
    {
        @"C:\Users\da[t]",
        @"C:\Users\d]t",
        @"C:\Users\Logs[2024]",
        @"C:\Users\da*t",
        @"C:\Users\da?t",
    };

    [Theory]
    [MemberData(nameof(MetacharHomes))]
    public void AnchoredCredentialRulesStillProtect_UnderMetacharHome(string home)
    {
        var g = GuardForHome(home);

        // Each path is protected ONLY by an anchored directory rule (the leaf is not a protected basename),
        // so it exercises the glob-matched anchored path, not the basename list.
        AssertDenied(g, home + @"\.aws\credentials");
        AssertDenied(g, home + @"\.ssh\known_hosts");
        AssertDenied(g, home + @"\.azure\accessTokens.json");
        AssertDenied(g, home + @"\.kube\config");
    }

    [Theory]
    [MemberData(nameof(MetacharHomes))]
    public void OrdinaryFileUnderMetacharHome_StaysAllowed(string home)
    {
        // The fix must not over-block: a plain file under a bracketed home is still scannable.
        var g = GuardForHome(home);
        Assert.True(g.Check(home + @"\projects\app\build\output.txt").IsAllowed,
            "an ordinary file under a metachar home must stay allowed");
    }

    [Fact]
    public void MetacharInAppDataBase_StillProtects()
    {
        // The AppData base is derived from the profile, so the metacharacter reaches %APPDATA% rules too.
        var g = GuardForHome(@"C:\Users\da[t]");
        AssertDenied(g, @"C:\Users\da[t]\AppData\Roaming\Microsoft\Vault\x");
    }

    private static void AssertDenied(ProtectedPaths g, string path)
        => Assert.False(g.Check(path).IsAllowed, $"expected protected (denied): {path}");
}
