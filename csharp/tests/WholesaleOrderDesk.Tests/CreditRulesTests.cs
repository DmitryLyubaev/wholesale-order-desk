using System.Text.Json;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class CreditRulesTests
{
    private static readonly DateOnly Dec1 = new(2026, 12, 1);

    private static Customer C001() => new("C001", "Harbour Foods", 500000,
        [
            new Invoice("INV-1001", 320000, InvoiceStatus.Open, new DateOnly(2026, 11, 20)),
            new Invoice("INV-1002", 80000, InvoiceStatus.Open, new DateOnly(2026, 11, 10)),
            new Invoice("INV-1003", 100000, InvoiceStatus.Cancelled, new DateOnly(2026, 11, 5)),
        ],
        [
            new Payment("PAY-2001", 150000, PaymentStatus.Cleared),
            new Payment("PAY-2002", 70000, PaymentStatus.Pending),
        ]);

    private static Customer C006() => new("C006", "Eastside Wholesale", 100000,
        [
            new Invoice("INV-6001", 70000, InvoiceStatus.Open, new DateOnly(2026, 11, 12)),
            new Invoice("INV-6002", 50000, InvoiceStatus.Open, new DateOnly(2026, 11, 28)),
        ],
        []);

    [Fact]
    public void C001BalanceOwed() => Assert.Equal(250000, CreditRules.BalanceOwedCents(C001()));

    [Fact]
    public void C001PendingPayments() => Assert.Equal(70000, CreditRules.PendingPaymentsCents(C001()));

    [Fact]
    public void C001ClearedPayments() => Assert.Equal(150000, CreditRules.ClearedPaymentsCents(C001()));

    [Fact]
    public void C001ExactlyAtLimitApproves()
    {
        var r = CreditRules.Check(C001(), 250000, Dec1);
        Assert.Equal("approve", r.Decision);
        Assert.Equal(0, r.ShortfallCents);
        Assert.Equal(250000, r.AvailableCreditCents);
        Assert.Equal("WITHIN_AVAILABLE_CREDIT", r.ReasonCode);
        Assert.Equal("Approved: order is within available credit of $2,500.00.", r.ReasonText);
        Assert.Equal("C001", r.CustomerId);
        Assert.Equal("Harbour Foods", r.CustomerName);
        Assert.Equal(500000, r.CreditLimitCents);
        Assert.Equal(250000, r.BalanceOwedCents);
        Assert.Equal(70000, r.PendingPaymentsCents);
        Assert.Equal(250000, r.OrderTotalCents);
        Assert.Empty(r.HoldReasons);
        Assert.Equal(0, r.OverdueCents);
        Assert.Null(r.OldestOverdueInvoiceId);
        Assert.Null(r.OldestOverdueDays);
    }

    [Fact]
    public void C001OneCentOverHolds()
    {
        var r = CreditRules.Check(C001(), 250001, Dec1);
        Assert.Equal("hold", r.Decision);
        Assert.Equal(1, r.ShortfallCents);
        Assert.Equal("EXCEEDS_AVAILABLE_CREDIT", r.ReasonCode);
        Assert.Equal(["EXCEEDS_AVAILABLE_CREDIT"], r.HoldReasons);
        Assert.Equal("Held: order exceeds available credit of $2,500.00 by $0.01. " +
            "$700.00 in pending payments not yet counted.", r.ReasonText);
    }

    [Fact]
    public void C006AlreadyOverLimit()
    {
        var r = CreditRules.Check(C006(), 1, Dec1);
        Assert.Equal(-20000, r.AvailableCreditCents);
        Assert.Equal("hold", r.Decision);
        Assert.Equal(20001, r.ShortfallCents);
        Assert.Equal("Held: order exceeds available credit of -$200.00 by $200.01.", r.ReasonText);
    }

    [Fact]
    public void Cc22OldestInvoicePaidFirstApproves()
    {
        var r = CreditRules.Check(C001(), 100000, new DateOnly(2026, 12, 11));
        Assert.Equal("approve", r.Decision);
        Assert.Equal(0, r.OverdueCents);
    }

    [Fact]
    public void Cc24OverdueOnlyHold()
    {
        var r = CreditRules.Check(C001(), 100000, new DateOnly(2026, 12, 21));
        Assert.Equal("hold", r.Decision);
        Assert.Equal("OVERDUE_INVOICE", r.ReasonCode);
        Assert.Equal(["OVERDUE_INVOICE"], r.HoldReasons);
        Assert.Equal(0, r.ShortfallCents);
        Assert.Equal(250000, r.OverdueCents);
        Assert.Equal("INV-1001", r.OldestOverdueInvoiceId);
        Assert.Equal(31, r.OldestOverdueDays);
        Assert.Equal("Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. " +
            "$700.00 in pending payments not yet counted.", r.ReasonText);
    }

    [Fact]
    public void Cc25BothReasons()
    {
        var r = CreditRules.Check(C001(), 300000, new DateOnly(2026, 12, 21));
        Assert.Equal("hold", r.Decision);
        Assert.Equal("OVERDUE_INVOICE", r.ReasonCode);
        Assert.Equal(["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"], r.HoldReasons);
        Assert.Equal(50000, r.ShortfallCents);
        Assert.Equal("Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. " +
            "It also exceeds available credit of $2,500.00 by $500.00. " +
            "$700.00 in pending payments not yet counted.", r.ReasonText);
    }

    [Fact]
    public void Cc26TwoOverdueOverLimit()
    {
        var r = CreditRules.Check(C006(), 1, new DateOnly(2027, 1, 15));
        Assert.Equal(["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"], r.HoldReasons);
        Assert.Equal(120000, r.OverdueCents);
        Assert.Equal("INV-6001", r.OldestOverdueInvoiceId);
        Assert.Equal(64, r.OldestOverdueDays);
        Assert.Equal(-20000, r.AvailableCreditCents);
        Assert.Equal(20001, r.ShortfallCents);
        Assert.Equal("Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. " +
            "It also exceeds available credit of -$200.00 by $200.01.", r.ReasonText);
    }

    [Fact]
    public void ResultSerializesTwentyCamelCaseKeysWithExplicitNulls()
    {
        var r = CreditRules.Check(C001(), 250000, Dec1);
        using var doc = JsonDocument.Parse(
            JsonSerializer.Serialize(r, new JsonSerializerOptions(JsonSerializerDefaults.Web)));
        var root = doc.RootElement;
        var keys = root.EnumerateObject().Select(p => p.Name).Order(StringComparer.Ordinal).ToArray();
        string[] expected =
        [
            "availableCreditCents", "balanceOwedCents", "creditLimitCents", "customerId", "customerName",
            "decision", "holdReasons", "oldestOverdueDays", "oldestOverdueInvoiceId", "orderTotalCents",
            "lines", "overdueCents", "pendingPaymentsCents", "reasonCode", "reasonText", "shortfallCents", "shipTotalCents", "backOrderTotalCents", "originalTotalCents", "amendmentDeltaCents",
        ];
        Assert.Equal(expected.Order(StringComparer.Ordinal).ToArray(), keys);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("oldestOverdueInvoiceId").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("oldestOverdueDays").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("lines").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("shipTotalCents").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("backOrderTotalCents").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("originalTotalCents").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("amendmentDeltaCents").ValueKind);
        Assert.Equal("amendmentDeltaCents", root.EnumerateObject().Last().Name);
        Assert.Equal("originalTotalCents", root.EnumerateObject().Reverse().Skip(1).First().Name);
        Assert.Equal("backOrderTotalCents", root.EnumerateObject().Reverse().Skip(2).First().Name);
        Assert.Equal("shipTotalCents", root.EnumerateObject().Reverse().Skip(3).First().Name);
        Assert.Equal(0, root.GetProperty("holdReasons").GetArrayLength());
    }

    [Fact]
    public void TypedTotalCheckHasNoLines() =>
        Assert.Null(CreditRules.Check(C001(), 250000, Dec1).Lines);

    [Fact]
    public void Cc48LinesPushOverAvailable()
    {
        var c002 = new Customer("C002", "Ridgeway Catering", 300000, [], []);
        IReadOnlyList<Product> catalogue =
        [
            new("P002", "Basmati rice, 10 kg sack", 30,
                [new PriceBreak(1, 2850), new PriceBreak(5, 2700), new PriceBreak(25, 2000)]),
            new("P003", "Paper napkins, case of 2000", 9999, [new PriceBreak(1, 1999)]),
            new("P004", "Cool-room shelving unit", 4, [new PriceBreak(1, 250000), new PriceBreak(5, 230000)]),
        ];
        var priced = PricingRules.Price(catalogue,
            [new("P004", "1"), new("P002", "25"), new("P003", "1")]);
        var r = CreditRules.CheckPricedOrder(c002, catalogue, priced, Dec1);
        Assert.Equal(301999, r.OrderTotalCents);
        Assert.Equal("hold", r.Decision);
        Assert.Equal("EXCEEDS_AVAILABLE_CREDIT", r.ReasonCode);
        Assert.Equal(1999, r.ShortfallCents);
        Assert.Equal("Held: order exceeds available credit of $3,000.00 by $19.99.", r.ReasonText);
        Assert.NotNull(r.Lines);
        Assert.Equal([250000L, 50000L, 1999L], r.Lines.Select(l => l.LineTotalCents).ToArray());
    }

    private static readonly IReadOnlyList<Product> Shared =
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

    private static CreditCheckResult Stock(Customer c, DateOnly asOf, string id, string qty) =>
        CreditRules.CheckPricedOrder(c, Shared, PricingRules.Price(Shared, [new(id, qty)]), asOf);

    [Fact]
    public void StockOnlyHold()
    {
        var r = Stock(new("C002", "Ridgeway Catering", 300000, [], []), Dec1, "P001", "61");
        Assert.Equal(["INSUFFICIENT_STOCK"], r.HoldReasons);
        Assert.Equal("hold", r.Decision);
        Assert.Equal("INSUFFICIENT_STOCK", r.ReasonCode);
        Assert.Equal(0, r.ShortfallCents);
        Assert.Equal("Held: not enough stock of P001 (61 ordered, 60 available).", r.ReasonText);
    }

    [Fact]
    public void CreditThenStock()
    {
        var r = Stock(new("C002", "Ridgeway Catering", 300000, [], []), Dec1, "P004", "6");
        Assert.Equal(["EXCEEDS_AVAILABLE_CREDIT", "INSUFFICIENT_STOCK"], r.HoldReasons);
        Assert.Equal("EXCEEDS_AVAILABLE_CREDIT", r.ReasonCode);
        Assert.Equal("Held: order exceeds available credit of $3,000.00 by $10,800.00. " +
            "There is also not enough stock of P004 (6 ordered, 4 available).", r.ReasonText);
    }

    [Fact]
    public void OverdueCreditThenStock()
    {
        var r = Stock(C006(), new DateOnly(2027, 1, 15), "P006", "1");
        Assert.Equal(["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT", "INSUFFICIENT_STOCK"], r.HoldReasons);
        Assert.Equal("OVERDUE_INVOICE", r.ReasonCode);
        Assert.Equal("Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. " +
            "It also exceeds available credit of -$200.00 by $2,000.00. " +
            "There is also not enough stock of P006 (1 ordered, 0 available).", r.ReasonText);
    }

    [Fact]
    public void StockOnlyHoldKeepsPendingSentence()
    {
        var r = Stock(C001(), Dec1, "P006", "1");
        Assert.Equal(["INSUFFICIENT_STOCK"], r.HoldReasons);
        Assert.Equal("INSUFFICIENT_STOCK", r.ReasonCode);
        Assert.Equal(0, r.ShortfallCents);
        Assert.Equal("Held: not enough stock of P006 (1 ordered, 0 available). " +
            "$700.00 in pending payments not yet counted.", r.ReasonText);
    }

    [Fact]
    public void FullStockLinesStillApprove()
    {
        var r = Stock(C001(), Dec1, "P001", "60");
        Assert.Equal("approve", r.Decision);
        Assert.Empty(r.HoldReasons);
    }

    [Fact]
    public void TypedTotalNeverGetsStockReason() =>
        Assert.DoesNotContain("INSUFFICIENT_STOCK", CreditRules.Check(C001(), 1, Dec1).HoldReasons);

    private static readonly Customer C002Cust = new("C002", "Ridgeway Catering", 300000, [], []);

    private static CreditCheckResult Partial(Customer c, DateOnly asOf, bool allowPartial,
        params (string Id, string Qty)[] lines) =>
        CreditRules.CheckPricedOrder(c, Shared,
            PricingRules.Price(Shared, lines.Select(l => new OrderLineInput(l.Id, l.Qty)).ToArray()),
            asOf, allowPartial);

    [Fact]
    public void PartialShipsWhatIsInStock()
    {
        var r = Partial(C002Cust, Dec1, true, ("P001", "61"));
        Assert.Equal(54000, r.ShipTotalCents);
        Assert.Equal(900, r.BackOrderTotalCents);
        Assert.Equal("approve", r.Decision);
        Assert.Equal("WITHIN_AVAILABLE_CREDIT", r.ReasonCode);
        Assert.Empty(r.HoldReasons);
        Assert.Equal(0, r.ShortfallCents);
        Assert.Equal("Approved: ships $540.00 now, within available credit of $3,000.00. $9.00 on back order.", r.ReasonText);
    }

    [Fact]
    public void PartialOnFullStockIsReleaseFourApprove()
    {
        var r = Partial(C002Cust, Dec1, true, ("P001", "60"));
        Assert.Equal(54000, r.ShipTotalCents);
        Assert.Equal(0, r.BackOrderTotalCents);
        Assert.Equal("approve", r.Decision);
        Assert.Empty(r.HoldReasons);
        Assert.Equal("Approved: order is within available credit of $3,000.00.", r.ReasonText);
    }

    [Fact]
    public void PartialShipsInStockLineAndBackOrdersTheRest()
    {
        var r = Partial(C002Cust, Dec1, true, ("P006", "2"), ("P001", "60"));
        Assert.Equal(54000, r.ShipTotalCents);
        Assert.Equal(360000, r.BackOrderTotalCents);
        Assert.Equal("approve", r.Decision);
        Assert.Empty(r.HoldReasons);
        Assert.Equal(0, r.ShortfallCents);
        Assert.Equal("Approved: ships $540.00 now, within available credit of $3,000.00. $3,600.00 on back order.", r.ReasonText);
    }

    [Fact]
    public void PartialOffKeepsReleaseFourHoldAndNullAmounts()
    {
        var r = Partial(C002Cust, Dec1, false, ("P006", "2"), ("P001", "60"));
        Assert.Null(r.ShipTotalCents);
        Assert.Null(r.BackOrderTotalCents);
        Assert.Equal("hold", r.Decision);
        Assert.Equal(["EXCEEDS_AVAILABLE_CREDIT", "INSUFFICIENT_STOCK"], r.HoldReasons);
        Assert.Equal(114000, r.ShortfallCents);
        Assert.Equal("Held: order exceeds available credit of $3,000.00 by $1,140.00. " +
            "There is also not enough stock of P006 (2 ordered, 0 available).", r.ReasonText);
    }

    [Fact]
    public void PartialShipmentOverCreditHolds()
    {
        var r = Partial(C002Cust, Dec1, true, ("P004", "6"));
        Assert.Equal(920000, r.ShipTotalCents);
        Assert.Equal(460000, r.BackOrderTotalCents);
        Assert.Equal("hold", r.Decision);
        Assert.Equal("EXCEEDS_AVAILABLE_CREDIT", r.ReasonCode);
        Assert.Equal(["EXCEEDS_AVAILABLE_CREDIT"], r.HoldReasons);
        Assert.Equal(620000, r.ShortfallCents);
        Assert.Equal("Held: the shipment exceeds available credit of $3,000.00 by $6,200.00. $4,600.00 on back order.", r.ReasonText);
    }

    [Fact]
    public void PartialWithNothingInStockIsReleaseFourStockHold()
    {
        var r = Partial(C002Cust, Dec1, true, ("P006", "1"));
        Assert.Equal(0, r.ShipTotalCents);
        Assert.Equal(180000, r.BackOrderTotalCents);
        Assert.Equal("hold", r.Decision);
        Assert.Equal(["INSUFFICIENT_STOCK"], r.HoldReasons);
        Assert.Equal(0, r.ShortfallCents);
        Assert.Equal("Held: not enough stock of P006 (1 ordered, 0 available).", r.ReasonText);
    }

    [Fact]
    public void PartialOverdueHoldWhenTheShipmentFits()
    {
        var r = Partial(C001(), new DateOnly(2026, 12, 21), true, ("P001", "61"));
        Assert.Equal("hold", r.Decision);
        Assert.Equal("OVERDUE_INVOICE", r.ReasonCode);
        Assert.Equal(["OVERDUE_INVOICE"], r.HoldReasons);
        Assert.Equal(0, r.ShortfallCents);
        Assert.Equal(54000, r.ShipTotalCents);
        Assert.Equal(900, r.BackOrderTotalCents);
        Assert.Equal("Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. $9.00 on back order. $700.00 in pending payments not yet counted.", r.ReasonText);
    }

    [Fact]
    public void PartialOverdueThenShipmentCredit()
    {
        var r = Partial(C006(), new DateOnly(2027, 1, 15), true, ("P001", "61"));
        Assert.Equal(54000, r.ShipTotalCents);
        Assert.Equal(900, r.BackOrderTotalCents);
        Assert.Equal("hold", r.Decision);
        Assert.Equal("OVERDUE_INVOICE", r.ReasonCode);
        Assert.Equal(["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"], r.HoldReasons);
        Assert.Equal(74000, r.ShortfallCents);
        Assert.Equal("Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. " +
            "It also exceeds available credit of -$200.00 by $740.00. $9.00 on back order.", r.ReasonText);
    }

    [Fact]
    public void PartialKeepsBackOrderBeforePendingSentence()
    {
        var r = Partial(C001(), Dec1, true, ("P004", "6"));
        Assert.Equal(920000, r.ShipTotalCents);
        Assert.Equal(460000, r.BackOrderTotalCents);
        Assert.Equal(["EXCEEDS_AVAILABLE_CREDIT"], r.HoldReasons);
        Assert.Equal(670000, r.ShortfallCents);
        Assert.Equal("Held: the shipment exceeds available credit of $2,500.00 by $6,700.00. " +
            "$4,600.00 on back order. $700.00 in pending payments not yet counted.", r.ReasonText);
    }

    [Fact]
    public void TypedTotalCheckHasNullPartialAmounts()
    {
        var r = CreditRules.Check(C001(), 250000, Dec1);
        Assert.Null(r.ShipTotalCents);
        Assert.Null(r.BackOrderTotalCents);
    }

    private static CreditCheckResult Amend(Customer c, DateOnly asOf, bool allowPartial,
        (string Id, string Qty)[] original, (string Id, string Qty)[] amended)
    {
        PricingResult Price((string Id, string Qty)[] ls) =>
            PricingRules.Price(Shared, ls.Select(l => new OrderLineInput(l.Id, l.Qty)).ToArray());
        return CreditRules.CheckAmendedOrder(c, Shared, Price(amended), Price(original), asOf, allowPartial);
    }

    private static void ExpectAmended(CreditCheckResult r, long original, long delta, string decision,
        string code, string[] holds, long shortfall, string text)
    {
        Assert.Equal(original, r.OriginalTotalCents);
        Assert.Equal(delta, r.AmendmentDeltaCents);
        Assert.Equal(decision, r.Decision);
        Assert.Equal(code, r.ReasonCode);
        Assert.Equal(holds, r.HoldReasons);
        Assert.Equal(shortfall, r.ShortfallCents);
        Assert.Equal(text, r.ReasonText);
    }

    [Fact]
    public void Amend01ReducesQuantityOnly() =>
        ExpectAmended(Amend(C002Cust, Dec1, false, [("P001", "30")], [("P001", "20")]),
            31500, -10500, "approve", "AMENDMENT_REDUCES_ORDER", [], 0,
            "Approved: the amendment only reduces the order, from $315.00 to $210.00.");

    [Fact]
    public void Amend02AddsQuantity() =>
        ExpectAmended(Amend(C002Cust, Dec1, false, [("P001", "20")], [("P001", "30")]),
            21000, 10500, "approve", "WITHIN_AVAILABLE_CREDIT", [], 0,
            "Approved: order is within available credit of $3,000.00. The amendment adds $105.00.");

    [Fact]
    public void Amend03LessQuantityButDearerTotalIsNotAReduction() =>
        ExpectAmended(Amend(C002Cust, Dec1, false, [("P001", "55")], [("P001", "48")]),
            49500, 900, "approve", "WITHIN_AVAILABLE_CREDIT", [], 0,
            "Approved: order is within available credit of $3,000.00. The amendment adds $9.00.");

    [Fact]
    public void Amend04QuantityDropWithDearerTotalHolds() =>
        ExpectAmended(Amend(C002Cust, Dec1, false, [("P005", "1"), ("P002", "26")], [("P005", "1"), ("P002", "24")]),
            552000, 12800, "hold", "EXCEEDS_AVAILABLE_CREDIT", ["EXCEEDS_AVAILABLE_CREDIT"], 264800,
            "Held: order exceeds available credit of $3,000.00 by $2,648.00. The amendment adds $128.00.");

    [Fact]
    public void Amend05ReductionApprovesOverLimitOrder() =>
        ExpectAmended(Amend(C002Cust, Dec1, false, [("P005", "2")], [("P005", "1")]),
            1000000, -500000, "approve", "AMENDMENT_REDUCES_ORDER", [], 0,
            "Approved: the amendment only reduces the order, from $10,000.00 to $5,000.00.");

    [Fact]
    public void Amend06ReductionKeepsOverdueFields()
    {
        var r = Amend(C006(), new DateOnly(2027, 1, 15), false, [("P001", "30")], [("P001", "20")]);
        ExpectAmended(r, 31500, -10500, "approve", "AMENDMENT_REDUCES_ORDER", [], 0,
            "Approved: the amendment only reduces the order, from $315.00 to $210.00.");
        Assert.Equal(120000, r.OverdueCents);
        Assert.Equal("INV-6001", r.OldestOverdueInvoiceId);
        Assert.Equal(64, r.OldestOverdueDays);
    }

    [Fact]
    public void Amend07OverdueHoldGetsAddsSentence() =>
        ExpectAmended(Amend(C006(), new DateOnly(2027, 1, 15), false, [("P001", "20")], [("P001", "30")]),
            21000, 10500, "hold", "OVERDUE_INVOICE", ["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"], 51500,
            "Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. " +
            "It also exceeds available credit of -$200.00 by $515.00. The amendment adds $105.00.");

    [Fact]
    public void Amend08SwappedProductIsNotAReductionAndTakesOff() =>
        ExpectAmended(Amend(C002Cust, Dec1, false, [("P002", "4")], [("P003", "3")]),
            11400, -5403, "approve", "WITHIN_AVAILABLE_CREDIT", [], 0,
            "Approved: order is within available credit of $3,000.00. The amendment takes off $54.03.");

    [Fact]
    public void Amend09UnchangedTotal() =>
        ExpectAmended(Amend(C002Cust, Dec1, false, [("P001", "20")], [("P001", "20")]),
            21000, 0, "approve", "WITHIN_AVAILABLE_CREDIT", [], 0,
            "Approved: order is within available credit of $3,000.00. The amendment leaves the total unchanged.");

    [Fact]
    public void Amend10DroppedProductReduces() =>
        ExpectAmended(Amend(C002Cust, Dec1, false, [("P001", "20"), ("P003", "5")], [("P001", "20")]),
            30995, -9995, "approve", "AMENDMENT_REDUCES_ORDER", [], 0,
            "Approved: the amendment only reduces the order, from $309.95 to $210.00.");

    [Fact]
    public void Amend11RepeatedProductLinesCombine() =>
        ExpectAmended(Amend(C002Cust, Dec1, false, [("P001", "16"), ("P001", "14")], [("P001", "27")]),
            31500, -3150, "approve", "AMENDMENT_REDUCES_ORDER", [], 0,
            "Approved: the amendment only reduces the order, from $315.00 to $283.50.");

    [Fact]
    public void Amend12PartialReductionMentionsBackOrder()
    {
        var r = Amend(C002Cust, Dec1, true, [("P001", "70")], [("P001", "61")]);
        ExpectAmended(r, 63000, -8100, "approve", "AMENDMENT_REDUCES_ORDER", [], 0,
            "Approved: the amendment only reduces the order, from $630.00 to $549.00. $9.00 on back order.");
        Assert.Equal(54000, r.ShipTotalCents);
        Assert.Equal(900, r.BackOrderTotalCents);
    }

    [Fact]
    public void Amend13NonPartialReductionHasNullShipAndBackOrder()
    {
        var r = Amend(C002Cust, Dec1, false, [("P001", "70")], [("P001", "61")]);
        ExpectAmended(r, 63000, -8100, "approve", "AMENDMENT_REDUCES_ORDER", [], 0,
            "Approved: the amendment only reduces the order, from $630.00 to $549.00.");
        Assert.Null(r.ShipTotalCents);
        Assert.Null(r.BackOrderTotalCents);
        var line = Assert.Single(r.Lines!);
        Assert.Equal(60, line.AllocatedQuantity);
        Assert.Equal(1, line.ShortQuantity);
    }

    [Fact]
    public void Amend14SplitAmendedLinesCombine() =>
        ExpectAmended(Amend(C002Cust, Dec1, false, [("P001", "30")], [("P001", "12"), ("P001", "8")]),
            31500, -10500, "approve", "AMENDMENT_REDUCES_ORDER", [], 0,
            "Approved: the amendment only reduces the order, from $315.00 to $210.00.");

    [Fact]
    public void Amend15AddedProductHoldsWithPendingSentence() =>
        ExpectAmended(Amend(C001(), Dec1, false, [("P005", "1")], [("P005", "1"), ("P003", "5")]),
            500000, 9995, "hold", "EXCEEDS_AVAILABLE_CREDIT", ["EXCEEDS_AVAILABLE_CREDIT"], 259995,
            "Held: order exceeds available credit of $2,500.00 by $2,599.95. " +
            "$700.00 in pending payments not yet counted. The amendment adds $99.95.");

    [Fact]
    public void Amend16ReductionIgnoresPendingPayments() =>
        ExpectAmended(Amend(C001(), Dec1, false, [("P005", "2")], [("P005", "1")]),
            1000000, -500000, "approve", "AMENDMENT_REDUCES_ORDER", [], 0,
            "Approved: the amendment only reduces the order, from $10,000.00 to $5,000.00.");

    [Fact]
    public void PlainChecksGiveNullAmendmentFields()
    {
        foreach (var r in new[] { CreditRules.Check(C001(), 250000, Dec1), Partial(C001(), Dec1, false, ("P001", "2")) })
        {
            Assert.Null(r.OriginalTotalCents);
            Assert.Null(r.AmendmentDeltaCents);
        }
    }
}
