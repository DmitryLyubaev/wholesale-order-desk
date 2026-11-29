using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class OrderTotalTests
{
    [Theory]
    [InlineData("2500", 250000L)]
    [InlineData("2500.5", 250050L)]
    [InlineData("2500.01", 250001L)]
    [InlineData("0.01", 1L)]
    [InlineData("007.50", 750L)]
    [InlineData("999999999.99", 99999999999L)]
    public void ValidTotals(string text, long expected)
    {
        Assert.True(OrderTotal.TryParse(text, out var cents), "should parse: " + text);
        Assert.Equal(expected, cents);
    }

    [Theory]
    [InlineData("")]
    [InlineData("0")]
    [InlineData("0.00")]
    [InlineData("-5.00")]
    [InlineData("+5")]
    [InlineData("10.001")]
    [InlineData("1,000.00")]
    [InlineData(" 10.00")]
    [InlineData("10.00 ")]
    [InlineData("$10")]
    [InlineData("1.")]
    [InlineData(".5")]
    [InlineData("1e3")]
    [InlineData("\uFF11\uFF10.00")] // full-width "10.00"
    [InlineData("1000000000.00")]
    [InlineData("abc")]
    public void InvalidTotals(string text)
    {
        Assert.False(OrderTotal.TryParse(text, out _), "should reject: [" + text + "]");
    }

    [Fact]
    public void NullIsRejected()
    {
        Assert.False(OrderTotal.TryParse(null, out _));
    }
}
