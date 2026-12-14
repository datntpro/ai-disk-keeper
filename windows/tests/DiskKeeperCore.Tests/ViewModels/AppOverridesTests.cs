using DiskKeeperApp.ViewModels.Localization;
using Xunit;

namespace DiskKeeperCore.Tests.ViewModels;

public class AppOverridesTests
{
    [Theory]
    [InlineData("en", AppLanguage.English)]
    [InlineData("EN", AppLanguage.English)]
    [InlineData("en-US", AppLanguage.English)]
    [InlineData("vi", AppLanguage.Vietnamese)]
    [InlineData(" vi-VN ", AppLanguage.Vietnamese)]
    [InlineData("vi_VN", AppLanguage.Vietnamese)]
    public void Language_parses_known_values(string input, AppLanguage expected)
        => Assert.Equal(expected, AppOverrides.ParseLanguage(input));

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("  ")]
    [InlineData("fr")]
    [InlineData("-vi")]
    public void Language_ignores_unset_or_unknown(string? input)
        => Assert.Null(AppOverrides.ParseLanguage(input));

    [Theory]
    [InlineData("light", "light")]
    [InlineData("DARK", "dark")]
    [InlineData(" dark ", "dark")]
    [InlineData("auto", null)]
    [InlineData(null, null)]
    public void Theme_parses_light_dark_only(string? input, string? expected)
        => Assert.Equal(expected, AppOverrides.ParseTheme(input));
}
