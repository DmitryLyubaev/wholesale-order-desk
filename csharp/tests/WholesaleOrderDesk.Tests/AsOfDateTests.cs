using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class AsOfDateTests
{
    [Theory]
    [InlineData("2026-12-01")]
    [InlineData("2028-02-29")]
    [InlineData("2000-02-29")]
    [InlineData("0001-01-01")]
    [InlineData("9999-12-31")]
    public void ValidDatesParse(string text)
    {
        Assert.True(AsOfDate.TryParse(text, out var d));
        Assert.Equal(text, d.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture));
    }

    [Theory]
    [InlineData("")]
    [InlineData("2027-02-29")]
    [InlineData("1900-02-29")]
    [InlineData("2026-02-30")]
    [InlineData("2026-13-01")]
    [InlineData("2026-00-10")]
    [InlineData("2026-12-00")]
    [InlineData("0000-01-01")]
    [InlineData("2026-12-1")]
    [InlineData("2026/12/01")]
    [InlineData("20261201")]
    [InlineData("2026-12-01T00:00")]
    [InlineData(" 2026-12-01")]
    [InlineData("2026-12-01 ")]
    [InlineData("２０２６-12-01")]
    public void InvalidDatesRejected(string text) => Assert.False(AsOfDate.TryParse(text, out _));

    [Fact]
    public void NullRejected() => Assert.False(AsOfDate.TryParse(null, out _));

    [Theory]
    [InlineData("2026-11-20", "2026-12-21", 31)]
    [InlineData("2026-11-20", "2026-12-20", 30)]
    [InlineData("2026-11-10", "2026-12-11", 31)]
    [InlineData("2026-11-12", "2027-01-15", 64)]
    [InlineData("2026-10-01", "2026-12-01", 61)]
    [InlineData("2028-02-28", "2028-03-01", 2)]
    [InlineData("2027-02-28", "2027-03-01", 1)]
    [InlineData("2026-12-21", "2026-11-20", -31)]
    public void DayDifferences(string from, string to, int days)
    {
        Assert.True(AsOfDate.TryParse(from, out var f));
        Assert.True(AsOfDate.TryParse(to, out var t));
        Assert.Equal(days, t.DayNumber - f.DayNumber);
    }

    [Fact]
    public void TodayUtcMatchesUtcClock()
    {
        var before = DateOnly.FromDateTime(DateTime.UtcNow);
        var today = AsOfDate.TodayUtc();
        var after = DateOnly.FromDateTime(DateTime.UtcNow);
        Assert.InRange(today.DayNumber, before.DayNumber, after.DayNumber);
    }
}
