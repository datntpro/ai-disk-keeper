using DiskKeeperApp.ViewModels.Cleanup;
using DiskKeeperApp.ViewModels.Localization;
using DiskKeeperCore.Cleanup;
using DiskKeeperCore.Model;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class BlockerLocalizationTests
{
    public static IEnumerable<object[]> AllCodes() =>
        Enum.GetValues<BlockerCode>().Select(c => new object[] { c });

    [Theory]
    [MemberData(nameof(AllCodes))]
    public void Every_blocker_code_has_a_real_string_in_both_languages(BlockerCode code)
    {
        string token = CleanupBlocker.CodeStringFor(code);
        Assert.True(CleanupBlocker.TryParseCode(token + ":some detail", out var parsed, out var detail));
        Assert.Equal(code, parsed);
        Assert.Equal("some detail", detail);

        var en = Strings.For(AppLanguage.English);
        var vi = Strings.For(AppLanguage.Vietnamese);
        string key = "blocker." + token;
        Assert.NotEqual(key, en[key]);
        Assert.NotEqual(key, vi[key]);
        Assert.NotEqual(en[key], vi[key]);

        string enText = BlockerPresentation.FromAuditCode(token + ":x", en);
        string viText = BlockerPresentation.FromAuditCode(token + ":x", vi);
        Assert.DoesNotContain(token, enText);
        Assert.DoesNotContain(token, viText);
        Assert.NotEqual(enText, viText);
    }

    [Fact]
    public void Audit_code_with_detail_folds_the_detail_in()
    {
        var vi = Strings.For(AppLanguage.Vietnamese);
        Assert.Contains("node.exe", BlockerPresentation.FromAuditCode("inUse:node.exe", vi));
        Assert.Contains(".env, id_rsa", BlockerPresentation.FromAuditCode("containsProtectedContent:.env|id_rsa", vi));
    }

    [Fact]
    public void Unknown_audit_code_never_shows_the_raw_token()
    {
        var vi = Strings.For(AppLanguage.Vietnamese);
        string text = BlockerPresentation.FromAuditCode("someFutureCode:zzz", vi);
        Assert.DoesNotContain("someFutureCode", text);
        Assert.Equal(vi["blocker.unknown"], text);
    }

    [Fact]
    public void Engine_blocker_codes_round_trip_through_audit_reason()
    {
        var vi = Strings.For(AppLanguage.Vietnamese);
        var b = CleanupBlocker.ParentChanged("pin lost");
        Assert.Equal(BlockerPresentation.Localize(b, vi), BlockerPresentation.FromAuditCode(b.AuditReason, vi));
    }

    [Fact]
    public void History_row_localizes_reasons_in_vi_and_en()
    {
        var rec = new AuditRecord
        {
            Path = @"C:\u\a", Result = "skipped", Bytes = 1, Method = "recycleBin", Tool = new ToolId("test"),
            Reasons = new[] { "keepTier", "protectedContentScanIncomplete:5000" },
        };
        var en = new CleanupHistoryRow(rec, Strings.For(AppLanguage.English));
        var vi = new CleanupHistoryRow(rec, Strings.For(AppLanguage.Vietnamese));
        Assert.DoesNotContain("keepTier", en.DetailText);
        Assert.DoesNotContain("protectedContentScanIncomplete", vi.DetailText);
        Assert.Contains("Giữ lại", vi.DetailText);
        Assert.Contains("Marked Keep", en.DetailText);
    }
}
