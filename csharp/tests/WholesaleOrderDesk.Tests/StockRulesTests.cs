using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class StockRulesTests
{
    private static readonly IReadOnlyList<Product> Catalogue =
    [
        new("P001", "Crushed tomatoes, carton of 12", 60,
            [new PriceBreak(1, 1200), new PriceBreak(10, 1050), new PriceBreak(50, 900)]),
        new("P002", "Basmati rice, 10 kg sack", 30,
            [new PriceBreak(1, 2850), new PriceBreak(5, 2700), new PriceBreak(25, 2000)]),
        new("P003", "Paper napkins, case of 2000", 9999, [new PriceBreak(1, 1999)]),
        new("P004", "Cool-room shelving unit", 4, [new PriceBreak(1, 250000), new PriceBreak(5, 230000)]),
        new("P005", "Walk-in cool room, prefabricated", 9999, [new PriceBreak(1, 500000)]),
        new("P006", "Commercial ice machine", 0, [new PriceBreak(1, 180000)]),
    ];

    public static TheoryData<string, string, string> Rows => new()
    {
        { "P001:60", "60/0", "" },
        { "P001:61", "60/1", "P001,61,60" },
        { "P001:40,P001:21", "40/0,20/1", "P001,61,60" },
        { "P001:30,P001:30", "30/0,30/0", "" },
        { "P001:60,P001:5", "60/0,0/5", "P001,65,60" },
        { "P001:31,P006:1,P001:30", "31/0,0/1,29/1", "P001,61,60;P006,1,0" },
        { "P006:2,P001:1,P006:3", "0/2,1/0,0/3", "P006,5,0" },
        { "P003:9999", "9999/0", "" },
    };

    [Theory]
    [MemberData(nameof(Rows))]
    public void AllocatesAndReportsShortages(string lines, string allocation, string shortItems)
    {
        var input = lines.Split(',').Select(l => l.Split(':')).Select(a => new OrderLineInput(a[0], a[1])).ToList();
        var priced = PricingRules.Price(Catalogue, input);
        var allocated = StockRules.Allocate(Catalogue, priced.Lines);

        Assert.Equal(allocation, string.Join(",", allocated.Select(l => $"{l.AllocatedQuantity}/{l.ShortQuantity}")));
        var shortages = StockRules.Shortages(Catalogue, allocated);
        Assert.Equal(shortItems, string.Join(";", shortages.Select(s => $"{s.ProductId},{s.OrderedQuantity},{s.AvailableQuantity}")));
    }

    [Fact]
    public void AllocationLeavesPricesAndInputUntouched()
    {
        var priced = PricingRules.Price(Catalogue, [new("P001", "61")]);
        var allocated = StockRules.Allocate(Catalogue, priced.Lines);
        Assert.Equal(priced.Lines[0].LineTotalCents, allocated[0].LineTotalCents);
        Assert.Equal(0, priced.Lines[0].AllocatedQuantity);
    }
}
