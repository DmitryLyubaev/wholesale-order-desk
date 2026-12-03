using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class PricingRulesTests
{
    private static Product P(string id, string name, params (int Min, long Cents)[] breaks) =>
        new(id, name, 9999, breaks.Select(b => new PriceBreak(b.Min, b.Cents)).ToList());

    private static readonly IReadOnlyList<Product> Catalogue =
    [
        P("P001", "Crushed tomatoes, carton of 12", (1, 1200), (10, 1050), (50, 900)),
        P("P002", "Basmati rice, 10 kg sack", (1, 2850), (5, 2700), (25, 2000)),
        P("P003", "Paper napkins, case of 2000", (1, 1999)),
        P("P004", "Cool-room shelving unit", (1, 250000), (5, 230000)),
        P("P005", "Walk-in cool room, prefabricated", (1, 500000)),
    ];

    private static readonly IReadOnlyList<Product> LimitCatalogue =
    [
        P("X", "Limit", (1, 99_999_999_999)),
        P("Y", "One cent", (1, 1)),
    ];

    private static OrderLineInput L(string id, string qty) => new(id, qty);

    [Theory]
    [InlineData("1", 1)]
    [InlineData("9999", 9999)]
    [InlineData("010", 10)]
    [InlineData("0001", 1)]
    public void ParsesValidQuantities(string text, int expected)
    {
        Assert.True(PricingRules.TryParseQuantity(text, out var q));
        Assert.Equal(expected, q);
    }

    [Theory]
    [InlineData("0")]
    [InlineData("0000")]
    [InlineData("-1")]
    [InlineData("+1")]
    [InlineData("1.5")]
    [InlineData("")]
    [InlineData(" 5")]
    [InlineData("5 ")]
    [InlineData("10000")]
    [InlineData("00001")]
    [InlineData("1e3")]
    [InlineData("１０")]
    [InlineData("٣")]
    [InlineData(null)]
    public void RejectsInvalidQuantities(string? text)
    {
        Assert.False(PricingRules.TryParseQuantity(text, out var q));
        Assert.Equal(0, q);
    }

    [Theory]
    [InlineData(1, 1, 1200)]
    [InlineData(9, 1, 1200)]
    [InlineData(10, 10, 1050)]
    [InlineData(49, 10, 1050)]
    [InlineData(50, 50, 900)]
    [InlineData(9999, 50, 900)]
    public void ReachedBreakPicksHighestBreakNotAboveQuantity(int qty, int minQty, long cents)
    {
        var b = PricingRules.ReachedBreak(Catalogue[0], qty);
        Assert.Equal(minQty, b.MinQuantity);
        Assert.Equal(cents, b.UnitPriceCents);
    }

    [Fact]
    public void NineOfP001IsBreakOne()
    {
        var r = PricingRules.Price(Catalogue, [L("P001", "9")]);
        Assert.Equal(PricingError.None, r.Error);
        Assert.Equal(10800, r.OrderTotalCents);
        var line = Assert.Single(r.Lines);
        Assert.Equal(new PricedLine("P001", "Crushed tomatoes, carton of 12", 9, 9, 1200, 1, 10800, 0, 0), line);
    }

    [Theory]
    [InlineData("10", 10500, 1050, 10)]
    [InlineData("50", 45000, 900, 50)]
    public void SingleLineBreaks(string qty, long total, long unit, int brk)
    {
        var r = PricingRules.Price(Catalogue, [L("P001", qty)]);
        Assert.Equal(total, r.OrderTotalCents);
        Assert.Equal(unit, r.Lines[0].UnitPriceCents);
        Assert.Equal(brk, r.Lines[0].BreakMinQuantity);
    }

    [Fact]
    public void SameProductLinesCombine()
    {
        var r = PricingRules.Price(Catalogue, [L("P001", "6"), L("P001", "6")]);
        Assert.Equal(12600, r.OrderTotalCents);
        Assert.All(r.Lines, l =>
        {
            Assert.Equal(1050, l.UnitPriceCents);
            Assert.Equal(10, l.BreakMinQuantity);
            Assert.Equal(12, l.PricedQuantity);
            Assert.Equal(6300, l.LineTotalCents);
        });
    }

    [Fact]
    public void InterleavedLinesCombineAndKeepRequestOrder()
    {
        var r = PricingRules.Price(Catalogue, [L("P002", "3"), L("P001", "2"), L("P002", "2")]);
        Assert.Equal(15900, r.OrderTotalCents);
        Assert.Equal([8100L, 2400L, 5400L], r.Lines.Select(l => l.LineTotalCents).ToArray());
        Assert.Equal(["P002", "P001", "P002"], r.Lines.Select(l => l.ProductId).ToArray());
        Assert.Equal(5, r.Lines[0].PricedQuantity);
        Assert.Equal(2700, r.Lines[2].UnitPriceCents);
        Assert.Equal(2, r.Lines[1].PricedQuantity);
    }

    [Fact]
    public void LargestQuantityOfDearestProductFitsInOrderLimit()
    {
        var r = PricingRules.Price(Catalogue, [L("P005", "9999")]);
        Assert.Equal(4_999_500_000, r.OrderTotalCents);
    }

    [Fact]
    public void CombinedQuantityOverLimitReportsLineWhereItGoesOver()
    {
        var r = PricingRules.Price(Catalogue, [L("P003", "9999"), L("P003", "1")]);
        Assert.Equal(PricingError.InvalidQuantity, r.Error);
        Assert.Equal(2, r.ErrorLine);
    }

    [Fact]
    public void CombinedQuantityErrorNamesTheCrossingLineNotTheLast()
    {
        var r = PricingRules.Price(Catalogue,
            [L("P003", "9000"), L("P001", "1"), L("P003", "1000"), L("P003", "1")]);
        Assert.Equal(PricingError.InvalidQuantity, r.Error);
        Assert.Equal(3, r.ErrorLine);
    }

    [Fact]
    public void UnknownProductBeforeLaterBadQuantity()
    {
        var r = PricingRules.Price(Catalogue, [L("P999", "1"), L("P001", "0")]);
        Assert.Equal(PricingError.UnknownProduct, r.Error);
        Assert.Equal(1, r.ErrorLine);
    }

    [Fact]
    public void QuantityGrammarIsCheckedBeforeProductLookup()
    {
        var r = PricingRules.Price(Catalogue, [L("P999", "abc")]);
        Assert.Equal(PricingError.InvalidQuantity, r.Error);
        Assert.Equal(1, r.ErrorLine);
    }

    [Fact]
    public void LineErrorsBeatCombinedQuantityAcrossLines()
    {
        var r = PricingRules.Price(Catalogue, [L("P003", "9999"), L("P003", "9999"), L("P999", "1")]);
        Assert.Equal(PricingError.UnknownProduct, r.Error);
        Assert.Equal(3, r.ErrorLine);
    }

    [Fact]
    public void TotalExactlyAtLimitIsAllowed()
    {
        var r = PricingRules.Price(LimitCatalogue, [L("X", "1")]);
        Assert.Equal(PricingError.None, r.Error);
        Assert.Equal(99_999_999_999, r.OrderTotalCents);
    }

    [Fact]
    public void TotalOneCentOverLimitIsRejected()
    {
        var r = PricingRules.Price(LimitCatalogue, [L("X", "1"), L("Y", "1")]);
        Assert.Equal(PricingError.OrderTotalTooLarge, r.Error);
        Assert.Equal(0, r.ErrorLine);
    }

    [Fact]
    public void SingleLineOverLimitIsRejected()
    {
        var r = PricingRules.Price(LimitCatalogue, [L("X", "2")]);
        Assert.Equal(PricingError.OrderTotalTooLarge, r.Error);
        Assert.Equal(0, r.ErrorLine);
    }

    [Fact]
    public void EnormousProductIsRejectedWithoutOverflow()
    {
        IReadOnlyList<Product> cat = [P("Z", "Huge", (1, 99_999_999_999))];
        var r = PricingRules.Price(cat, [L("Z", "9999")]);
        Assert.Equal(PricingError.OrderTotalTooLarge, r.Error);
    }
}
