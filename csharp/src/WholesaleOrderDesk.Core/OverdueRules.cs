namespace WholesaleOrderDesk.Core;

public sealed record OverdueSummary(long OverdueCents, string? OldestInvoiceId, int? OldestDays);

public static class OverdueRules
{
    private const int OverdueAfterDays = 30;

    public static OverdueSummary Summarise(Customer c, DateOnly asOf)
    {
        // Oldest-first allocation of the cleared total over open invoices.
        var remaining = CreditRules.ClearedPaymentsCents(c);
        var unpaid = new List<(Invoice Invoice, long Cents)>();
        foreach (var inv in c.Invoices.Where(i => i.Status == InvoiceStatus.Open)
                     .OrderBy(i => i.DueDate).ThenBy(i => i.Id, StringComparer.Ordinal))
        {
            var absorbed = Math.Min(Math.Max(remaining, 0), inv.AmountCents);
            remaining -= absorbed;
            unpaid.Add((inv, inv.AmountCents - absorbed));
        }

        var overdue = unpaid
            .Where(u => u.Cents > 0 && asOf.DayNumber - u.Invoice.DueDate.DayNumber > OverdueAfterDays)
            .ToList();
        if (overdue.Count == 0) return new OverdueSummary(0, null, null);

        // Chosen independently of the allocation order above.
        var oldest = overdue.Select(u => u.Invoice)
            .Aggregate((best, next) => IsOlder(next, best) ? next : best);
        return new OverdueSummary(overdue.Sum(u => u.Cents), oldest.Id,
            asOf.DayNumber - oldest.DueDate.DayNumber);
    }

    private static bool IsOlder(Invoice a, Invoice b) =>
        a.DueDate != b.DueDate ? a.DueDate < b.DueDate : string.CompareOrdinal(a.Id, b.Id) < 0;
}
