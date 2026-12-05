namespace WholesaleOrderDesk.Core;

public enum InvoiceStatus { Open, Cancelled }

public enum PaymentStatus { Cleared, Pending }

public sealed record Invoice(string Id, long AmountCents, InvoiceStatus Status, DateOnly DueDate);

public sealed record Payment(string Id, long AmountCents, PaymentStatus Status);

public sealed record Customer(string Id, string Name, long CreditLimitCents,
    IReadOnlyList<Invoice> Invoices, IReadOnlyList<Payment> Payments);

public sealed record CreditCheckResult(string CustomerId, string CustomerName,
    long CreditLimitCents, long BalanceOwedCents, long PendingPaymentsCents,
    long AvailableCreditCents, long OrderTotalCents, string Decision,
    string ReasonCode, string ReasonText, long ShortfallCents,
    IReadOnlyList<string> HoldReasons, long OverdueCents,
    string? OldestOverdueInvoiceId, int? OldestOverdueDays,
    IReadOnlyList<PricedLine>? Lines, long? ShipTotalCents, long? BackOrderTotalCents,
    long? OriginalTotalCents, long? AmendmentDeltaCents);

/// <summary>
/// What saved orders take from a check: the customer's open order totals, and every customer's open quantities
/// per product (release 8); the customer's dispatched orders as open invoices <c>ORD-{n}</c>, and every customer's
/// dispatched quantities per product (release 11). Both dispatched members default to empty.
/// </summary>
public sealed record OpenOrders(long CreditCents, IReadOnlyDictionary<string, int> Quantities)
{
    public static OpenOrders None { get; } = new(0, new Dictionary<string, int>().AsReadOnly());

    public IReadOnlyList<Invoice> DispatchedInvoices { get; init; } = [];

    public IReadOnlyDictionary<string, int> DispatchedQuantities { get; init; } =
        new Dictionary<string, int>().AsReadOnly();
}

public sealed class CustomerDataException(string message) : Exception(message);

public sealed record PriceBreak(int MinQuantity, long UnitPriceCents);

public sealed record Product(string Id, string Name, int AvailableQuantity, IReadOnlyList<PriceBreak> Breaks);

public sealed record OrderLineInput(string ProductId, string Quantity);

public sealed record PricedLine(string ProductId, string ProductName, int Quantity, int PricedQuantity,
    long UnitPriceCents, int BreakMinQuantity, long LineTotalCents, int AllocatedQuantity, int ShortQuantity);

public sealed record StockShortage(string ProductId, int OrderedQuantity, int AvailableQuantity);

public enum PricingError { None, InvalidQuantity, UnknownProduct, OrderTotalTooLarge }

public sealed record PricingResult(PricingError Error, int ErrorLine,
    IReadOnlyList<PricedLine> Lines, long OrderTotalCents);

public sealed class ProductDataException(string message) : Exception(message);
