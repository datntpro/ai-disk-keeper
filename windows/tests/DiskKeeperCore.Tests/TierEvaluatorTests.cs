using DiskKeeperCore.Model;
using DiskKeeperCore.Rules;
using Xunit;

namespace DiskKeeperCore.Tests;

public class TierEvaluatorTests
{
    private static readonly DateTimeOffset Now = new(2026, 11, 30, 12, 0, 0, TimeSpan.Zero);

    private static LoadedRule Rule(RiskTier baseTier, params TierWhenEntry[] when) => new()
    {
        Tool = ToolId.Codex,
        Id = "codex.x",
        Title = "x",
        Category = ItemCategory.AiToolData,
        Paths = new[] { @"C:\Users\dat\.codex\sessions" },
        Match = new RuleMatch { Kind = MatchKind.Self },
        Tier = baseTier,
        TierWhen = when,
        Explanation = "x",
    };

    private static TierWhenEntry When(TierCondition cond, RiskTier tier) => new() { If = cond, Tier = tier };

    [Fact]
    public void NoConditions_UsesBaseTier()
    {
        var rule = Rule(RiskTier.Review);
        Assert.Equal(RiskTier.Review, TierEvaluator.Evaluate(rule, new ItemFacts(Now, 0), Now));
    }

    [Fact]
    public void NewerThanDays_Holds_WhenRecent()
    {
        var rule = Rule(RiskTier.Review, When(new TierCondition { NewerThanDays = 7 }, RiskTier.Keep));
        var recent = new ItemFacts(Now.AddDays(-1), 0);
        Assert.Equal(RiskTier.Keep, TierEvaluator.Evaluate(rule, recent, Now));
    }

    [Fact]
    public void OlderThanDays_Holds_WhenOld()
    {
        var rule = Rule(RiskTier.Review, When(new TierCondition { OlderThanDays = 30 }, RiskTier.Safe));
        var old = new ItemFacts(Now.AddDays(-40), 0);
        Assert.Equal(RiskTier.Safe, TierEvaluator.Evaluate(rule, old, Now));
    }

    [Fact]
    public void MostRestrictiveWins_RegardlessOfOrder()
    {
        // Both conditions hold for a 40-day-old item: keep (newer? no) ... build one where two hold.
        var rule = Rule(RiskTier.Safe,
            When(new TierCondition { OlderThanDays = 1 }, RiskTier.Review),
            When(new TierCondition { SizeOverMB = 1 }, RiskTier.Keep));
        var facts = new ItemFacts(Now.AddDays(-10), sizeAllocated: 5_000_000);
        Assert.Equal(RiskTier.Keep, TierEvaluator.Evaluate(rule, facts, Now));
    }

    [Fact]
    public void SizeOverMB_UsesDecimalMegabytes()
    {
        var rule = Rule(RiskTier.Safe, When(new TierCondition { SizeOverMB = 1 }, RiskTier.Review));
        Assert.Equal(RiskTier.Review, TierEvaluator.Evaluate(rule, new ItemFacts(Now, 1_000_001), Now));
        Assert.Equal(RiskTier.Safe, TierEvaluator.Evaluate(rule, new ItemFacts(Now, 999_999), Now));
    }

    [Fact]
    public void FutureModification_CountsAsAgeZero()
    {
        var rule = Rule(RiskTier.Review, When(new TierCondition { NewerThanDays = 1 }, RiskTier.Keep));
        var future = new ItemFacts(Now.AddDays(5), 0);
        Assert.Equal(RiskTier.Keep, TierEvaluator.Evaluate(rule, future, Now));
    }

    [Fact]
    public void MarkerExists_Gates()
    {
        var rule = Rule(RiskTier.Safe, When(new TierCondition { MarkerExists = ".git" }, RiskTier.Keep));
        Assert.Equal(RiskTier.Safe, TierEvaluator.Evaluate(rule, new ItemFacts(Now, 0), Now));
        var withMarker = new ItemFacts(Now, 0, new HashSet<string> { ".git" });
        Assert.Equal(RiskTier.Keep, TierEvaluator.Evaluate(rule, withMarker, Now));
    }
}
