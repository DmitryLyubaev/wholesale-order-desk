namespace WholesaleOrderDesk.Core;

public static class CreditRules
{
    /// <summary>Sum of cleared payments; the single place both balance owed and allocation use.</summary>
    public static long ClearedPaymentsCents(Customer c) =>
        c.Payments.Where(p => p.Status == PaymentStatus.Cleared).Sum(p => p.AmountCents);

    public static long BalanceOwedCents(Customer c)
    {
        var invoiced = c.Invoices.Where(i => i.Status == InvoiceStatus.Open).Sum(i => i.AmountCents);
        return invoiced - ClearedPaymentsCents(c);
    }

    public static long PendingPaymentsCents(Customer c) =>
        c.Payments.Where(p => p.Status == PaymentStatus.Pending).Sum(p => p.AmountCents);

    public static CreditCheckResult Check(Customer c, long orderTotalCents, DateOnly asOf) =>
        Evaluate(c, orderTotalCents, asOf, null, []);

    public static CreditCheckResult CheckPricedOrder(Customer c, IReadOnlyList<Product> catalogue,
        PricingResult priced, DateOnly asOf)
    {
        var allocated = StockRules.Allocate(catalogue, priced.Lines);
        return Evaluate(c, priced.OrderTotalCents, asOf, allocated, StockRules.Shortages(catalogue, allocated));
    }

    private static CreditCheckResult Evaluate(Customer c, long orderTotalCents, DateOnly asOf,
        IReadOnlyList<PricedLine>? lines, IReadOnlyList<StockShortage> shortages)
    {
        var owed = BalanceOwedCents(c);
        var pending = PendingPaymentsCents(c);
        var available = c.CreditLimitCents - owed;
        var overdue = OverdueRules.Summarise(c, asOf);

        var reasons = new List<string>();
        if (overdue.OverdueCents > 0) reasons.Add("OVERDUE_INVOICE");
        var exceeds = orderTotalCents > available;
        if (exceeds) reasons.Add("EXCEEDS_AVAILABLE_CREDIT");
        var shortfall = exceeds ? orderTotalCents - available : 0;
        if (shortages.Count > 0) reasons.Add("INSUFFICIENT_STOCK");

        var sentences = new List<string>();
        if (reasons.Count == 0)
        {
            sentences.Add($"Approved: order is within available credit of {Money.Format(available)}.");
        }
        else
        {
            if (overdue.OverdueCents > 0)
                sentences.Add($"Held: {Money.Format(overdue.OverdueCents)} overdue; oldest unpaid invoice " +
                    $"{overdue.OldestInvoiceId} is {overdue.OldestDays} days past due.");
            if (exceeds)
                sentences.Add((overdue.OverdueCents > 0 ? "It also exceeds" : "Held: order exceeds") +
                    $" available credit of {Money.Format(available)} by {Money.Format(shortfall)}.");
            if (shortages.Count > 0)
            {
                var items = string.Join(", ", shortages.Select(s =>
                    $"{s.ProductId} ({s.OrderedQuantity} ordered, {s.AvailableQuantity} available)"));
                sentences.Add((sentences.Count > 0 ? "There is also not enough" : "Held: not enough") +
                    $" stock of {items}.");
            }
            if (pending > 0)
                sentences.Add($"{Money.Format(pending)} in pending payments not yet counted.");
        }

        var decision = reasons.Count == 0 ? "approve" : "hold";
        var code = reasons.Count == 0 ? "WITHIN_AVAILABLE_CREDIT" : reasons[0];
        return new CreditCheckResult(c.Id, c.Name, c.CreditLimitCents, owed, pending,
            available, orderTotalCents, decision, code, string.Join(' ', sentences), shortfall,
            reasons, overdue.OverdueCents, overdue.OldestInvoiceId, overdue.OldestDays, lines);
    }
}
