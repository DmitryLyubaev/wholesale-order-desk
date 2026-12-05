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

/// <summary>
/// Dispatched orders in a check (release 11): they join the customer's invoices once, in the one path every check
/// goes through, and their quantities leave the stock. Figures are those of OS-31 to OS-34 of spec/order-scenarios.json.
/// </summary>
public class DispatchedOrderRulesTests
{
    private static readonly DateOnly Dec1 = Fixtures.Dec1;
    private static readonly IReadOnlyList<Product> Products = Fixtures.Products;

    private static OpenOrders Dispatched(string due, long cents = 21000, int p001 = 20) =>
        new(0, new Dictionary<string, int>())
        {
            DispatchedInvoices = [new Invoice("ORD-1", cents, InvoiceStatus.Open, DateOnly.Parse(due))],
            DispatchedQuantities = new Dictionary<string, int> { ["P001"] = p001 },
        };

    [Fact]
    public void DispatchedInvoiceJoinsTheBalance()
    {
        var result = CreditRules.Check(Fixtures.Customer("C002"), 280000, Dec1, Dispatched("2026-12-31"));
        Assert.Equal(21000, result.BalanceOwedCents);
        Assert.Equal(279000, result.AvailableCreditCents);
        Assert.Equal(1000, result.ShortfallCents);
        Assert.Equal("Held: order exceeds available credit of $2,790.00 by $10.00.", result.ReasonText);
    }

    [Fact]
    public void WithDispatchedInvoicesAppendsAfterTheDataFileInvoices()
    {
        var customer = Fixtures.Customer("C004");
        var open = Dispatched("2026-12-31");
        var combined = CreditRules.WithDispatchedInvoices(customer, open);
        Assert.Equal([.. customer.Invoices, .. open.DispatchedInvoices], combined.Invoices);
        Assert.Same(customer, CreditRules.WithDispatchedInvoices(customer, OpenOrders.None));
    }

    [Fact]
    public void DispatchedInvoiceFallsOverdueAt31Days()
    {
        var c002 = Fixtures.Customer("C002");
        var open = Dispatched("2026-12-31");
        var onTime = CreditRules.Check(c002, 10000, new DateOnly(2027, 1, 30), open);
        Assert.Equal("approve", onTime.Decision);
        Assert.Equal(0, onTime.OverdueCents);
        Assert.Equal("Approved: order is within available credit of $2,790.00.", onTime.ReasonText);

        var late = CreditRules.Check(c002, 10000, new DateOnly(2027, 1, 31), open);
        Assert.Equal("hold", late.Decision);
        Assert.Equal("OVERDUE_INVOICE", late.ReasonCode);
        Assert.Equal(21000, late.OverdueCents);
        Assert.Equal("ORD-1", late.OldestOverdueInvoiceId);
        Assert.Equal(31, late.OldestOverdueDays);
        Assert.Equal("Held: $210.00 overdue; oldest unpaid invoice ORD-1 is 31 days past due.", late.ReasonText);
    }

    [Fact]
    public void CheckBeforeTheDispatchStillCountsTheInvoice()
    {
        var result = CreditRules.Check(Fixtures.Customer("C002"), 10000, new DateOnly(2026, 11, 20), Dispatched("2026-12-31"));
        Assert.Equal(21000, result.BalanceOwedCents);
        Assert.Equal(0, result.OverdueCents);
        Assert.Equal("approve", result.Decision);
    }

    [Fact]
    public void DispatchedInvoicesArePaidOldestFirst()
    {
        // C004 has cleared payments of $800.00: INV-4001 absorbs $500.00 of them (it is older), ORD-1 the other $300.00.
        var result = CreditRules.Check(Fixtures.Customer("C004"), 10000, new DateOnly(2027, 1, 31),
            Dispatched("2026-12-31", cents: 42000, p001: 40));
        Assert.Equal(12000, result.BalanceOwedCents);
        Assert.Equal(188000, result.AvailableCreditCents);
        Assert.Equal(12000, result.OverdueCents);
        Assert.Equal("ORD-1", result.OldestOverdueInvoiceId);
        Assert.Equal(31, result.OldestOverdueDays);
        Assert.Equal("Held: $120.00 overdue; oldest unpaid invoice ORD-1 is 31 days past due.", result.ReasonText);
    }

    [Fact]
    public void TheInvoiceIsCountedOnceInTypedPricedAndAmendedChecks()
    {
        var customer = Fixtures.Customer("C002");
        var open = Dispatched("2026-12-31");
        var priced = Fixtures.Priced(("P001", "10"));
        var typed = CreditRules.Check(customer, 10500, Dec1, open);
        var plain = CreditRules.CheckPricedOrder(customer, Products, priced, Dec1, false, open);
        var amended = CreditRules.CheckAmendedOrder(customer, Products, priced, Fixtures.Priced(("P001", "20")), Dec1, false, open);
        Assert.All(new[] { typed, plain, amended }, r =>
        {
            Assert.Equal(21000, r.BalanceOwedCents);
            Assert.Equal(279000, r.AvailableCreditCents);
        });
        Assert.Equal("Approved: the amendment only reduces the order, from $210.00 to $105.00.", amended.ReasonText);
    }

    [Fact]
    public void DispatchedQuantitiesLeaveTheStockWithoutAnOpenOrdersNote()
    {
        var result = CreditRules.CheckPricedOrder(Fixtures.Customer("C002"), Products, Fixtures.Priced(("P001", "21")), Dec1,
            false, Dispatched("2026-12-31", cents: 42000, p001: 40));
        Assert.Equal("Held: not enough stock of P001 (21 ordered, 20 available).", result.ReasonText);
        Assert.Equal(20, result.Lines![0].AllocatedQuantity);
        Assert.Equal(1, result.Lines[0].ShortQuantity);
    }

    [Fact]
    public void DispatchedAndOpenQuantitiesBothComeOffAndNeverBelowZero()
    {
        var open = new OpenOrders(0, new Dictionary<string, int> { ["P001"] = 30 })
        {
            DispatchedQuantities = new Dictionary<string, int> { ["P001"] = 40 },
        };
        var result = CreditRules.CheckPricedOrder(Fixtures.Customer("C002"), Products, Fixtures.Priced(("P001", "11")), Dec1, false, open);
        Assert.Equal("Held: not enough stock of P001 (11 ordered, 0 available, 30 on open orders).", result.ReasonText);
    }
}
