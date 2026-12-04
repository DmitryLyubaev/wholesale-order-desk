using System.Text.Json;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

/// <summary>The real customers and catalogue, for tests that run the rules as of 2026-12-01.</summary>
internal static class Fixtures
{
    public static readonly DateOnly Dec1 = new(2026, 12, 1);
    public static readonly string DataPath = CustomerStore.FindDefaultDataPath(AppContext.BaseDirectory)
        ?? throw new InvalidOperationException("data/customers.json not found");
    private static readonly IReadOnlyList<Customer> Customers = CustomerStore.Load(DataPath);
    public static readonly IReadOnlyList<Product> Products =
        ProductStore.Load(Path.Combine(Path.GetDirectoryName(DataPath)!, "products.json"));

    public static Customer Customer(string id) => Customers.Single(c => c.Id == id);

    public static PricingResult Priced(params (string Product, string Quantity)[] lines)
    {
        var priced = PricingRules.Price(Products, lines.Select(l => new OrderLineInput(l.Product, l.Quantity)).ToList());
        Assert.Equal(PricingError.None, priced.Error);
        return priced;
    }
}

/// <summary>
/// The credit rules with open orders counted (release 8), on the real data as of 2026-12-01. Expected
/// bodies are the ones in spec/credit-check-cases.json and spec/order-scenarios.json.
/// </summary>
public class OpenOrderRulesTests
{
    private static readonly DateOnly Dec1 = Fixtures.Dec1;
    private static readonly JsonSerializerOptions Web = new(JsonSerializerDefaults.Web);
    private static readonly IReadOnlyList<Product> Products = Fixtures.Products;

    private static Customer Customer(string id) => Fixtures.Customer(id);

    private static PricingResult Priced(params (string Product, string Quantity)[] lines) => Fixtures.Priced(lines);

    private static OpenOrders Open(long creditCents, string? product = null, int quantity = 0) =>
        new(creditCents, product is null ? new Dictionary<string, int>() : new Dictionary<string, int> { [product] = quantity });

    /// <summary>The expected body of a case in spec/credit-check-cases.json, written compactly.</summary>
    private static string ExpectedBody(string caseId)
    {
        var repo = Path.GetDirectoryName(Path.GetDirectoryName(Fixtures.DataPath))!;
        var path = Path.Combine(repo, "spec", "credit-check-cases.json");
        using var doc = JsonDocument.Parse(File.ReadAllText(path));
        var found = doc.RootElement.GetProperty("cases").EnumerateArray()
            .Single(c => c.GetProperty("id").GetString() == caseId);
        return JsonSerializer.Serialize(found.GetProperty("expect").GetProperty("body"));
    }

    [Fact]
    public void NoOpenOrdersGivesCc01() =>
        Assert.Equal(ExpectedBody("CC-01"),
            JsonSerializer.Serialize(CreditRules.Check(Customer("C001"), 100000, Dec1, OpenOrders.None), Web));

    [Fact]
    public void NoOpenOrdersGivesCc79() =>
        Assert.Equal(ExpectedBody("CC-79"),
            JsonSerializer.Serialize(CreditRules.CheckPricedOrder(Customer("C002"), Products,
                Priced(("P006", "2"), ("P001", "60")), Dec1, true, OpenOrders.None), Web));

    [Fact]
    public void NullMeansNoOpenOrders() =>
        Assert.Equal(ExpectedBody("CC-01"),
            JsonSerializer.Serialize(CreditRules.Check(Customer("C001"), 100000, Dec1, null), Web));

    [Fact]
    public void TypedCheckCountsOpenCreditOs13()
    {
        // OS-13.2: order 1 (P001 x 20, $210.00) is open; a typed total has no lines, so only the credit counts.
        var r = CreditRules.Check(Customer("C002"), 280000, Dec1, Open(21000, "P001", 20));
        Assert.Equal(
            """{"customerId":"C002","customerName":"Ridgeway Catering","creditLimitCents":300000,"balanceOwedCents":0,"pendingPaymentsCents":0,"availableCreditCents":279000,"orderTotalCents":280000,"decision":"hold","reasonCode":"EXCEEDS_AVAILABLE_CREDIT","reasonText":"Held: order exceeds available credit of $2,790.00 ($210.00 on open orders) by $10.00.","shortfallCents":1000,"holdReasons":["EXCEEDS_AVAILABLE_CREDIT"],"overdueCents":0,"oldestOverdueInvoiceId":null,"oldestOverdueDays":null,"lines":null,"shipTotalCents":null,"backOrderTotalCents":null,"originalTotalCents":null,"amendmentDeltaCents":null}""",
            JsonSerializer.Serialize(r, Web));
    }

    [Fact]
    public void OpenQuantityHoldsBackStockOs15()
    {
        // OS-15.2: order 1 (P001 x 40, $420.00) is open; P001 has 60 in the catalogue.
        var r = CreditRules.CheckPricedOrder(Customer("C002"), Products, Priced(("P001", "21")), Dec1, false,
            Open(42000, "P001", 40));
        Assert.Equal(
            """{"customerId":"C002","customerName":"Ridgeway Catering","creditLimitCents":300000,"balanceOwedCents":0,"pendingPaymentsCents":0,"availableCreditCents":258000,"orderTotalCents":22050,"decision":"hold","reasonCode":"INSUFFICIENT_STOCK","reasonText":"Held: not enough stock of P001 (21 ordered, 20 available, 40 on open orders).","shortfallCents":0,"holdReasons":["INSUFFICIENT_STOCK"],"overdueCents":0,"oldestOverdueInvoiceId":null,"oldestOverdueDays":null,"lines":[{"productId":"P001","productName":"Crushed tomatoes, carton of 12","quantity":21,"pricedQuantity":21,"unitPriceCents":1050,"breakMinQuantity":10,"lineTotalCents":22050,"allocatedQuantity":20,"shortQuantity":1}],"shipTotalCents":null,"backOrderTotalCents":null,"originalTotalCents":null,"amendmentDeltaCents":null}""",
            JsonSerializer.Serialize(r, Web));
    }

    [Fact]
    public void NothingLeftAfterBackOrderOs22()
    {
        // OS-22.2: order 1 (P001 x 61, $549.00, one on back order) is open; 61 is more than the catalogue's 60.
        var r = CreditRules.CheckPricedOrder(Customer("C002"), Products, Priced(("P001", "1")), Dec1, false,
            Open(54900, "P001", 61));
        Assert.Equal(245100, r.AvailableCreditCents);
        Assert.Equal(0, r.Lines![0].AllocatedQuantity);
        Assert.Equal(1, r.Lines[0].ShortQuantity);
        Assert.Equal("Held: not enough stock of P001 (1 ordered, 0 available, 61 on open orders).", r.ReasonText);
    }

    [Fact]
    public void OtherProductsShortageHasNoOpenNote()
    {
        // Only a product with an open quantity gets the note.
        var r = CreditRules.CheckPricedOrder(Customer("C002"), Products, Priced(("P001", "21"), ("P006", "1")), Dec1,
            false, Open(0, "P001", 40));
        Assert.Equal("Held: not enough stock of P001 (21 ordered, 20 available, 40 on open orders), " +
            "P006 (1 ordered, 0 available).", r.ReasonText);
    }

    [Fact]
    public void NegativeAvailableCreditIsFormatted()
    {
        var r = CreditRules.Check(Customer("C002"), 10000, Dec1, Open(310000));
        Assert.Equal(-10000, r.AvailableCreditCents);
        Assert.Equal(20000, r.ShortfallCents);
        Assert.Equal("Held: order exceeds available credit of -$100.00 ($3,100.00 on open orders) by $200.00.",
            r.ReasonText);
    }

    [Fact]
    public void PartialApproveNamesOpenCredit()
    {
        var r = CreditRules.CheckPricedOrder(Customer("C002"), Products, Priced(("P006", "2"), ("P001", "60")), Dec1,
            true, Open(10000));
        Assert.Equal(290000, r.AvailableCreditCents);
        Assert.Equal("Approved: ships $540.00 now, within available credit of $2,900.00 ($100.00 on open orders). " +
            "$3,600.00 on back order.", r.ReasonText);
    }

    [Fact]
    public void ShipmentExceedsNamesOpenCredit()
    {
        var r = CreditRules.CheckPricedOrder(Customer("C002"), Products, Priced(("P006", "2"), ("P001", "60")), Dec1,
            true, Open(250000));
        Assert.Equal("Held: the shipment exceeds available credit of $500.00 ($2,500.00 on open orders) by $40.00. " +
            "$3,600.00 on back order.", r.ReasonText);
    }

    [Fact]
    public void OverdueAlsoExceedsNamesOpenCredit()
    {
        var r = CreditRules.Check(Customer("C001"), 100000, new DateOnly(2026, 12, 21), Open(200000));
        Assert.Equal(50000, r.AvailableCreditCents);
        Assert.Equal("Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. " +
            "It also exceeds available credit of $500.00 ($2,000.00 on open orders) by $500.00. " +
            "$700.00 in pending payments not yet counted.", r.ReasonText);
    }

    [Fact]
    public void AmendmentCountsOpenOrders()
    {
        var r = CreditRules.CheckAmendedOrder(Customer("C002"), Products, Priced(("P001", "21")), Priced(("P001", "20")),
            Dec1, false, Open(21000));
        Assert.Equal("Approved: order is within available credit of $2,790.00 ($210.00 on open orders). " +
            "The amendment adds $10.50.", r.ReasonText);
    }
}
