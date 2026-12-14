using DiskKeeperCore.Model;
using DiskKeeperCore.Rules;
using DiskKeeperCore.Safety;
using Xunit;

namespace DiskKeeperCore.Tests;

public class RuleLoaderTests
{
    private static WindowsEnvironment Env =>
        WindowsEnvironment.FromProfile(@"C:\Users\dat", @"C:\Users\dat\AppData\Local\Temp");

    private static RuleLoader Loader => new(Env, new ProtectedPaths(Env));

    private const string ValidClaude = @"{
      ""schemaVersion"": 1,
      ""tool"": { ""id"": ""claude-code"", ""name"": ""Claude Code"" },
      ""protect"": [ ""${CLAUDE_CONFIG_DIR:-%USERPROFILE%\\.claude}\\settings*.json"" ],
      ""rules"": [
        { ""id"": ""claude-code.transcripts"", ""title"": ""Transcripts"", ""category"": ""aiToolData"",
          ""paths"": [ ""${CLAUDE_CONFIG_DIR:-%USERPROFILE%\\.claude}\\projects"" ],
          ""match"": { ""kind"": ""children"", ""depth"": 2, ""glob"": ""*.jsonl"", ""type"": ""file"" },
          ""tier"": ""review"",
          ""tierWhen"": [ { ""if"": { ""newerThanDays"": 7 }, ""tier"": ""keep"" } ],
          ""explanation"": ""One conversation."" },
        { ""id"": ""claude-code.todos"", ""title"": ""Todos"", ""category"": ""aiToolData"",
          ""paths"": [ ""%USERPROFILE%\\.claude\\todos"" ],
          ""match"": { ""kind"": ""self"" }, ""tier"": ""safe"",
          ""explanation"": ""Todo lists."" }
      ]
    }";

    [Fact]
    public void LoadsValidFile_ExpandsWindowsPaths()
    {
        var r = Loader.LoadText("claude-code.json", ValidClaude);
        Assert.Empty(r.Errors);
        Assert.Equal(2, r.Rules.Count);

        var transcripts = r.Rules.Single(x => x.Id == "claude-code.transcripts");
        Assert.Equal(@"C:\Users\dat\.claude\projects", transcripts.Paths.Single());
        Assert.Equal(ItemCategory.AiToolData, transcripts.Category);
        Assert.Equal(RiskTier.Review, transcripts.Tier);
        Assert.Equal(MatchKind.Children, transcripts.Match.Kind);
        Assert.Single(transcripts.TierWhen);

        Assert.Contains(@"C:\Users\dat\.claude\settings*.json", r.ProtectPatterns);
    }

    [Fact]
    public void RejectsBuiltInOnlyCategory()
    {
        var json = ValidClaude.Replace(@"""category"": ""aiToolData""", @"""category"": ""largeFile""");
        var r = Loader.LoadText("x.json", json);
        Assert.Empty(r.Rules);
        Assert.Contains(r.Errors, e => e.Message.Contains("invalidValue") && e.JsonPath.Contains("category"));
    }

    [Fact]
    public void RejectsUnsupportedSchemaVersion()
    {
        var json = ValidClaude.Replace(@"""schemaVersion"": 1", @"""schemaVersion"": 2");
        var r = Loader.LoadText("x.json", json);
        Assert.Empty(r.Rules);
        Assert.Contains(r.Errors, e => e.Message.Contains("unsupportedSchemaVersion"));
    }

    [Fact]
    public void RejectsUnknownKey()
    {
        var json = ValidClaude.Replace(@"""match"": { ""kind"": ""self"" }", @"""match"": { ""kind"": ""self"" }, ""foo"": 1");
        var r = Loader.LoadText("x.json", json);
        Assert.Empty(r.Rules);
        Assert.Contains(r.Errors, e => e.Message.Contains("unknownKey"));
    }

    [Fact]
    public void RejectsInvalidJson()
    {
        var r = Loader.LoadText("x.json", "{ not json }");
        Assert.Contains(r.Errors, e => e.Message.Contains("invalidJSON"));
    }

    [Fact]
    public void DropsPathTargetingProtectedLocation_WithWarning()
    {
        var json = @"{
          ""schemaVersion"": 1,
          ""tool"": { ""id"": ""system"", ""name"": ""System"" },
          ""rules"": [
            { ""id"": ""system.ssh"", ""title"": ""oops"", ""category"": ""systemJunk"",
              ""paths"": [ ""%USERPROFILE%\\.ssh"" ],
              ""match"": { ""kind"": ""self"" }, ""tier"": ""safe"",
              ""explanation"": ""should be dropped"" }
          ]
        }";
        var r = Loader.LoadText("sys.json", json);
        Assert.Empty(r.Errors);
        Assert.Empty(r.Rules);
        Assert.Contains(r.Warnings, w => w.Contains("protectedPathTarget"));
    }

    [Fact]
    public void RejectsRuleIdWithWrongToolPrefix()
    {
        var json = ValidClaude.Replace(@"""id"": ""claude-code.todos""", @"""id"": ""other.todos""");
        var r = Loader.LoadText("x.json", json);
        Assert.Empty(r.Rules);
        Assert.Contains(r.Errors, e => e.Message.Contains("invalidRuleID"));
    }

    /// <summary>Prefer the copied-next-to-assembly bundle; fall back to the source tree if content propagation differs.</summary>
    private static string LocateBundledRules()
    {
        if (Directory.Exists(RuleLoader.BundledRulesDirectory))
            return RuleLoader.BundledRulesDirectory;
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null)
        {
            var candidate = Path.Combine(dir.FullName, "src", "DiskKeeperCore", "Resources", "Rules");
            if (Directory.Exists(candidate)) return candidate;
            dir = dir.Parent;
        }
        return RuleLoader.BundledRulesDirectory;
    }

    [Fact]
    public void LoadsBundledWindowsRules()
    {
        var dir = LocateBundledRules();
        Assert.True(Directory.Exists(dir), $"bundled rules dir missing: {dir}");
        var r = Loader.LoadDirectory(dir);
        Assert.Empty(r.Errors);
        Assert.True(r.Rules.Count >= 7, $"expected >= 7 rules, got {r.Rules.Count}");
        Assert.Contains(r.Rules, x => x.Id == "claude-code.transcripts");
        Assert.Contains(r.Rules, x => x.Id == "system.temp");
    }

    [Fact]
    public void EveryBundledRuleHasAVietnameseTitleAndExplanation()
    {
        var r = Loader.LoadDirectory(LocateBundledRules());
        Assert.Empty(r.Errors);
        foreach (var rule in r.Rules)
        {
            Assert.True(rule.Localized.TryGetValue("vi", out var vi), $"{rule.Id} has no vi text");
            Assert.False(string.IsNullOrWhiteSpace(vi!.Title), $"{rule.Id} has no vi title");
            Assert.False(string.IsNullOrWhiteSpace(vi.Explanation), $"{rule.Id} has no vi explanation");
        }
    }

    [Fact]
    public void LoadDirectory_DeduplicatesRuleIdsAcrossFiles()
    {
        var tmp = Path.Combine(Path.GetTempPath(), "adk-rules-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(tmp);
        try
        {
            File.WriteAllText(Path.Combine(tmp, "a.json"), ValidClaude);
            File.WriteAllText(Path.Combine(tmp, "b.json"), ValidClaude); // same ids
            var r = Loader.LoadDirectory(tmp);
            Assert.Contains(r.Errors, e => e.Message.Contains("duplicateRuleID"));
        }
        finally
        {
            Directory.Delete(tmp, recursive: true);
        }
    }

    // #213 L3: machine-supplied base is glob-escaped in protect patterns (not in rule paths).
    [Fact]
    public void ExpandProtect_escapes_glob_chars_in_profile_and_env_base()
    {
        var env = WindowsEnvironment.FromProfile(@"D:\[w]\u", @"D:\[w]\t",
            new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) { ["CLAUDE_CONFIG_DIR"] = @"D:\[c]\cfg?" });
        Assert.Equal(@"D:\[[]w[]]\u\.credentials.json",
            RulePathExpander.ExpandProtect(env, @"%USERPROFILE%\.credentials.json"));
        Assert.Equal(@"D:\[[]c[]]\cfg[?]\auth*.json",
            RulePathExpander.ExpandProtect(env, @"${CLAUDE_CONFIG_DIR:-%USERPROFILE%\.claude}\auth*.json"));
        // rule paths stay literal
        Assert.Equal(@"D:\[w]\u\x", RulePathExpander.ExpandPath(env, @"%USERPROFILE%\x"));
    }

    [Fact]
    public void ExpandProtect_escaped_pattern_matches_literal_path_with_brackets()
    {
        // zz\keep.txt is NOT a built-in protect, so only the (escaped) rule pattern can deny it. Without
        // the escape, the "[w]" component is a character class matching just "w" and the path is allowed.
        var env = WindowsEnvironment.FromProfile(@"D:\[w]", @"D:\[w]\t");
        var pat = RulePathExpander.ExpandProtect(env, @"%USERPROFILE%\zz\keep.txt")!;
        var guard = new ProtectedPaths(env, new[] { pat }, IdentityPathResolver.Instance);
        Assert.False(guard.Check(@"D:\[w]\zz\keep.txt").IsAllowed);
        Assert.True(guard.Check(@"D:\[w]\zz\other.txt").IsAllowed);
    }
}
