using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class OverdueRulesTests
{
    private static DateOnly D(string s) { Assert.True(AsOfDate.TryParse(s, out var d)); return d; }

    private static Customer C001() => new("C001", "Harbour Foods", 500000,
        [
            new Invoice("INV-1001", 320000, InvoiceStatus.Open, D("2026-11-20")),
            new Invoice("INV-1002", 80000, InvoiceStatus.Open, D("2026-11-10")),
            new Invoice("INV-1003", 100000, InvoiceStatus.Cancelled, D("2026-11-05")),
        ],
        [
            new Payment("PAY-2001", 150000, PaymentStatus.Cleared),
            new Payment("PAY-2002", 70000, PaymentStatus.Pending),
        ]);

    private static Customer Make(IReadOnlyList<Invoice> inv, long cleared) =>
        new("X", "X", 0, inv, cleared > 0 ? [new Payment("P", cleared, PaymentStatus.Cleared)] : []);

    private static void Expect(OverdueSummary s, long cents, string? id, int? days)
    {
        Assert.Equal(cents, s.OverdueCents);
        Assert.Equal(id, s.OldestInvoiceId);
        Assert.Equal(days, s.OldestDays);
    }

    [Fact]
    public void C001OldestFirst() =>
        Expect(OverdueRules.Summarise(C001(), D("2026-12-21")), 250000, "INV-1001", 31);

    [Fact]
    public void C001At30Days() =>
        Expect(OverdueRules.Summarise(C001(), D("2026-12-20")), 0, null, null);

    [Fact]
    public void C001PaidInvoiceIsNotOverdue() =>
        Expect(OverdueRules.Summarise(C001(), D("2026-12-11")), 0, null, null);

    [Fact]
    public void TieOnDueDateAllocatesAFirstAndReportsB() =>
        Expect(OverdueRules.Summarise(Make(
            [new Invoice("B", 100, InvoiceStatus.Open, D("2026-01-01")),
             new Invoice("A", 100, InvoiceStatus.Open, D("2026-01-01"))], 100), D("2026-12-01")),
            100, "B", 334);

    [Fact]
    public void TieOnDueDateBothUnpaidPicksAById() =>
        Expect(OverdueRules.Summarise(Make(
            [new Invoice("B", 100, InvoiceStatus.Open, D("2026-01-01")),
             new Invoice("A", 100, InvoiceStatus.Open, D("2026-01-01"))], 0), D("2026-12-01")),
            200, "A", 334);

    [Fact]
    public void InCredit() =>
        Expect(OverdueRules.Summarise(Make(
            [new Invoice("I", 100, InvoiceStatus.Open, D("2026-01-01"))], 500), D("2026-12-01")),
            0, null, null);

    [Fact]
    public void NotYetDue() =>
        Expect(OverdueRules.Summarise(Make(
            [new Invoice("I", 100, InvoiceStatus.Open, D("2026-12-15"))], 0), D("2026-12-01")),
            0, null, null);

    [Fact]
    public void Cancelled() =>
        Expect(OverdueRules.Summarise(Make(
            [new Invoice("I", 100, InvoiceStatus.Cancelled, D("2026-01-01"))], 0), D("2026-12-01")),
            0, null, null);

    [Fact]
    public void OneCentRemainderCounts() =>
        Expect(OverdueRules.Summarise(Make(
            [new Invoice("INV-7001", 50000, InvoiceStatus.Open, D("2026-10-01")),
             new Invoice("INV-7002", 30000, InvoiceStatus.Open, D("2026-11-15"))], 49999), D("2026-12-01")),
            1, "INV-7001", 61);
}
