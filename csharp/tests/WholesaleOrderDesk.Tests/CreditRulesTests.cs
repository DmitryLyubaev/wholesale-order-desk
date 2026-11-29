using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class CreditRulesTests
{
    private static Customer C001() => new("C001", "Harbour Foods", 500000,
        [
            new Invoice("INV-1001", 320000, InvoiceStatus.Open),
            new Invoice("INV-1002", 80000, InvoiceStatus.Open),
            new Invoice("INV-1003", 100000, InvoiceStatus.Cancelled),
        ],
        [
            new Payment("PAY-2001", 150000, PaymentStatus.Cleared),
            new Payment("PAY-2002", 70000, PaymentStatus.Pending),
        ]);

    private static Customer C006() => new("C006", "Eastside Wholesale", 100000,
        [
            new Invoice("INV-6001", 70000, InvoiceStatus.Open),
            new Invoice("INV-6002", 50000, InvoiceStatus.Open),
        ],
        []);

    [Fact]
    public void C001BalanceOwed() => Assert.Equal(250000, CreditRules.BalanceOwedCents(C001()));

    [Fact]
    public void C001PendingPayments() => Assert.Equal(70000, CreditRules.PendingPaymentsCents(C001()));

    [Fact]
    public void C001ExactlyAtLimitApproves()
    {
        var r = CreditRules.Check(C001(), 250000);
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
    }

    [Fact]
    public void C001OneCentOverHolds()
    {
        var r = CreditRules.Check(C001(), 250001);
        Assert.Equal("hold", r.Decision);
        Assert.Equal(1, r.ShortfallCents);
        Assert.Equal("EXCEEDS_AVAILABLE_CREDIT", r.ReasonCode);
        Assert.Equal("Held: order exceeds available credit of $2,500.00 by $0.01. " +
            "$700.00 in pending payments not yet counted.", r.ReasonText);
    }

    [Fact]
    public void C006AlreadyOverLimit()
    {
        var r = CreditRules.Check(C006(), 1);
        Assert.Equal(-20000, r.AvailableCreditCents);
        Assert.Equal("hold", r.Decision);
        Assert.Equal(20001, r.ShortfallCents);
        Assert.Equal("Held: order exceeds available credit of -$200.00 by $200.01.", r.ReasonText);
    }
}
