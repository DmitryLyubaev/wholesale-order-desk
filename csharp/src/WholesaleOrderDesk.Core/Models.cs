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
    string? OldestOverdueInvoiceId, int? OldestOverdueDays);

public sealed class CustomerDataException(string message) : Exception(message);
