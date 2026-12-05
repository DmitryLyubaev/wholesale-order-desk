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

    /// <summary>
    /// The customer with the dispatched orders in <paramref name="open"/> after the data file's invoices: what the
    /// release 1 and 2 rules run on in every check that counts <paramref name="open"/>.
    /// </summary>
    public static Customer WithDispatchedInvoices(Customer c, OpenOrders open) =>
        open.DispatchedInvoices.Count == 0 ? c : c with { Invoices = [.. c.Invoices, .. open.DispatchedInvoices] };

    /// <summary>A typed total: open orders count for credit only. Null <paramref name="open"/> means none.</summary>
    public static CreditCheckResult Check(Customer c, long orderTotalCents, DateOnly asOf, OpenOrders? open = null) =>
        Evaluate(c, orderTotalCents, asOf, null, [], false, open ?? OpenOrders.None);

    public static CreditCheckResult CheckPricedOrder(Customer c, IReadOnlyList<Product> catalogue,
        PricingResult priced, DateOnly asOf, bool allowPartial = false, OpenOrders? open = null)
    {
        open ??= OpenOrders.None;
        // Dispatched and open quantities come off the catalogue first; the allocation then runs on the net figures unchanged.
        var net = catalogue.Select(p => p with
        {
            AvailableQuantity = Math.Max(0,
                p.AvailableQuantity - open.DispatchedQuantities.GetValueOrDefault(p.Id) - open.Quantities.GetValueOrDefault(p.Id)),
        }).ToList();
        var allocated = StockRules.Allocate(net, priced.Lines);
        return Evaluate(c, priced.OrderTotalCents, asOf, allocated, StockRules.Shortages(net, allocated),
            allowPartial, open);
    }

    // Every check (typed, priced, amended) ends here, so the dispatched invoices are added here, once.
    private static CreditCheckResult Evaluate(Customer dataCustomer, long orderTotalCents, DateOnly asOf,
        IReadOnlyList<PricedLine>? lines, IReadOnlyList<StockShortage> shortages, bool allowPartial,
        OpenOrders open)
    {
        var c = WithDispatchedInvoices(dataCustomer, open);
        var owed = BalanceOwedCents(c);
        var pending = PendingPaymentsCents(c);
        var available = c.CreditLimitCents - owed - open.CreditCents;
        // Every sentence that names the available credit names the open orders behind it too.
        var availableText = open.CreditCents > 0
            ? $"{Money.Format(available)} ({Money.Format(open.CreditCents)} on open orders)"
            : Money.Format(available);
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
                ? $"Approved: ships {Money.Format(shipTotal!.Value)} now, within available credit of {availableText}."
                : $"Approved: order is within available credit of {availableText}.");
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
                    $" available credit of {availableText} by {Money.Format(shortfall)}.");
            if (partial) sentences.Add($"{Money.Format(backOrderTotal!.Value)} on back order.");
            if (!partial && shortages.Count > 0)
            {
                var items = string.Join(", ", shortages.Select(s =>
                {
                    // The available figure is already net of open orders; say how many they hold.
                    var onOpen = open.Quantities.GetValueOrDefault(s.ProductId);
                    var note = onOpen > 0 ? $", {onOpen} on open orders" : "";
                    return $"{s.ProductId} ({s.OrderedQuantity} ordered, {s.AvailableQuantity} available{note})";
                }));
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
        PricingResult priced, PricingResult original, DateOnly asOf, bool allowPartial = false,
        OpenOrders? open = null)
    {
        var result = CheckPricedOrder(c, catalogue, priced, asOf, allowPartial, open);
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
