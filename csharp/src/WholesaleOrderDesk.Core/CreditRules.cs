namespace WholesaleOrderDesk.Core;

public static class CreditRules
{
    public static long BalanceOwedCents(Customer c)
    {
        var invoiced = c.Invoices.Where(i => i.Status == InvoiceStatus.Open).Sum(i => i.AmountCents);
        var paid = c.Payments.Where(p => p.Status == PaymentStatus.Cleared).Sum(p => p.AmountCents);
        return invoiced - paid;
    }

    public static long PendingPaymentsCents(Customer c) =>
        c.Payments.Where(p => p.Status == PaymentStatus.Pending).Sum(p => p.AmountCents);

    public static CreditCheckResult Check(Customer c, long orderTotalCents)
    {
        var owed = BalanceOwedCents(c);
        var pending = PendingPaymentsCents(c);
        var available = c.CreditLimitCents - owed;

        string decision, code, text;
        long shortfall;
        if (orderTotalCents <= available)
        {
            decision = "approve";
            code = "WITHIN_AVAILABLE_CREDIT";
            shortfall = 0;
            text = $"Approved: order is within available credit of {Money.Format(available)}.";
        }
        else
        {
            decision = "hold";
            code = "EXCEEDS_AVAILABLE_CREDIT";
            shortfall = orderTotalCents - available;
            text = $"Held: order exceeds available credit of {Money.Format(available)} by {Money.Format(shortfall)}.";
            if (pending > 0)
                text += $" {Money.Format(pending)} in pending payments not yet counted.";
        }

        return new CreditCheckResult(c.Id, c.Name, c.CreditLimitCents, owed, pending,
            available, orderTotalCents, decision, code, text, shortfall);
    }
}
