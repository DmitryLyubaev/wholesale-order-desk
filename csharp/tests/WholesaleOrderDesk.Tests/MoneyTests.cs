using System.Globalization;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class MoneyTests
{
    [Theory]
    [InlineData(0L, "$0.00")]
    [InlineData(1L, "$0.01")]
    [InlineData(50L, "$0.50")]
    [InlineData(250000L, "$2,500.00")]
    [InlineData(100000000L, "$1,000,000.00")]
    [InlineData(99999999999L, "$999,999,999.99")]
    [InlineData(-20000L, "-$200.00")]
    [InlineData(-1L, "-$0.01")]
    public void Formats(long cents, string expected)
    {
        Assert.Equal(expected, Money.Format(cents));
    }

    [Fact]
    public void DoesNotDependOnCurrentCulture()
    {
        var saved = CultureInfo.CurrentCulture;
        try
        {
            CultureInfo.CurrentCulture = new CultureInfo("de-DE");
            Assert.Equal("$2,500.00", Money.Format(250000));
        }
        finally { CultureInfo.CurrentCulture = saved; }
    }
}
