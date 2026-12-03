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
        PricingResult priced, DateOnly asOf, bool allowPartial = false)
    {
        var allocated = StockRules.Allocate(catalogue, priced.Lines);
        return Evaluate(c, priced.OrderTotalCents, asOf, allocated, StockRules.Shortages(catalogue, allocated),
            allowPartial);
    }

    private static CreditCheckResult Evaluate(Customer c, long orderTotalCents, DateOnly asOf,
        IReadOnlyList<PricedLine>? lines, IReadOnlyList<StockShortage> shortages,
        bool allowPartial = false)
    {
        var owed = BalanceOwedCents(c);
        var pending = PendingPaymentsCents(c);
        var available = c.CreditLimitCents - owed;
        var overdue = OverdueRules.Summarise(c, asOf);

        var reasons = new List<string>();
        if (overdue.OverdueCents > 0) reasons.Add("OVERDUE_INVOICE");

        long? shipTotal = null, backOrderTotal = null;
        var partial = false;
        if (allowPartial && lines is not null)
        {
            shipTotal = lines.Sum(l => l.AllocatedQuantity * l.UnitPriceCents);
            backOrderTotal = lines.Sum(l => l.ShortQuantity * l.UnitPriceCents);
            partial = lines.Any(l => l.AllocatedQuantity > 0) && lines.Any(l => l.ShortQuantity > 0);
        }

        var creditCents = partial ? shipTotal!.Value : orderTotalCents;
        var exceeds = creditCents > available;
        if (exceeds) reasons.Add("EXCEEDS_AVAILABLE_CREDIT");
        var shortfall = exceeds ? creditCents - available : 0;
        if (!partial && shortages.Count > 0) reasons.Add("INSUFFICIENT_STOCK");

        var sentences = new List<string>();
        if (reasons.Count == 0)
        {
            sentences.Add(partial
                ? $"Approved: ships {Money.Format(shipTotal!.Value)} now, within available credit of {Money.Format(available)}."
                : $"Approved: order is within available credit of {Money.Format(available)}.");
            if (partial) sentences.Add($"{Money.Format(backOrderTotal!.Value)} on back order.");
        }
        else
        {
            if (overdue.OverdueCents > 0)
                sentences.Add($"Held: {Money.Format(overdue.OverdueCents)} overdue; oldest unpaid invoice " +
                    $"{overdue.OldestInvoiceId} is {overdue.OldestDays} days past due.");
            if (exceeds)
                sentences.Add((overdue.OverdueCents > 0 ? "It also exceeds"
                        : partial ? "Held: the shipment exceeds" : "Held: order exceeds") +
                    $" available credit of {Money.Format(available)} by {Money.Format(shortfall)}.");
            if (partial) sentences.Add($"{Money.Format(backOrderTotal!.Value)} on back order.");
            if (!partial && shortages.Count > 0)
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
            reasons, overdue.OverdueCents, overdue.OldestInvoiceId, overdue.OldestDays, lines,
            shipTotal, backOrderTotal, null, null);
    }

    public static CreditCheckResult CheckAmendedOrder(Customer c, IReadOnlyList<Product> catalogue,
        PricingResult priced, PricingResult original, DateOnly asOf, bool allowPartial = false)
    {
        var result = CheckPricedOrder(c, catalogue, priced, asOf, allowPartial);
        var originalTotal = original.OrderTotalCents;
        var delta = result.OrderTotalCents - originalTotal;
        result = result with { OriginalTotalCents = originalTotal, AmendmentDeltaCents = delta };

        var amendedQty = CombinedQuantities(priced.Lines);
        var originalQty = CombinedQuantities(original.Lines);
        var noneIncreased = amendedQty.All(a => a.Value <= originalQty.GetValueOrDefault(a.Key));
        var someReduced = originalQty.Any(o => amendedQty.GetValueOrDefault(o.Key) < o.Value);
        var reduces = noneIncreased && someReduced && result.OrderTotalCents <= originalTotal;

        if (!reduces)
        {
            var sentence = delta > 0 ? $"The amendment adds {Money.Format(delta)}."
                : delta < 0 ? $"The amendment takes off {Money.Format(-delta)}."
                : "The amendment leaves the total unchanged.";
            return result with { ReasonText = $"{result.ReasonText} {sentence}" };
        }

        var lines = result.Lines!;
        var partial = allowPartial && lines.Any(l => l.AllocatedQuantity > 0) && lines.Any(l => l.ShortQuantity > 0);
        var text = $"Approved: the amendment only reduces the order, from {Money.Format(originalTotal)} " +
            $"to {Money.Format(result.OrderTotalCents)}.";
        if (partial) text += $" {Money.Format(result.BackOrderTotalCents!.Value)} on back order.";
        return result with
        {
            Decision = "approve", ReasonCode = "AMENDMENT_REDUCES_ORDER", ShortfallCents = 0,
            HoldReasons = [], ReasonText = text,
        };
    }

    private static Dictionary<string, int> CombinedQuantities(IReadOnlyList<PricedLine> lines) =>
        lines.GroupBy(l => l.ProductId).ToDictionary(g => g.Key, g => g.First().PricedQuantity);
}
