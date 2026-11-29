using System.Text.Json;

namespace WholesaleOrderDesk.Core;

public static class CustomerStore
{
    /// <summary>Loads customers in file order. Throws <see cref="CustomerDataException"/> on any problem.</summary>
    public static IReadOnlyList<Customer> Load(string path)
    {
        string json;
        try { json = File.ReadAllText(path); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            throw new CustomerDataException($"Cannot read customer data file '{path}': {ex.Message}");
        }

        try
        {
            using var doc = JsonDocument.Parse(json);
            var customers = new List<Customer>();
            foreach (var c in Prop(doc.RootElement, "customers", "root").EnumerateArray())
            {
                var id = Str(c, "id", "customer");
                var invoices = new List<Invoice>();
                foreach (var i in Prop(c, "invoices", id).EnumerateArray())
                {
                    var invId = Str(i, "id", "invoice");
                    invoices.Add(new Invoice(invId, NonNegativeCents(i, $"invoice {invId}"),
                        InvoiceStatusOf(Str(i, "status", "invoice")), DueDateOf(i, invId)));
                }
                var payments = new List<Payment>();
                foreach (var p in Prop(c, "payments", id).EnumerateArray())
                {
                    var payId = Str(p, "id", "payment");
                    payments.Add(new Payment(payId, NonNegativeCents(p, $"payment {payId}"),
                        PaymentStatusOf(Str(p, "status", "payment"))));
                }
                customers.Add(new Customer(id, Str(c, "name", id), Long(c, "creditLimitCents", id),
                    invoices, payments));
            }
            return customers;
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or FormatException)
        {
            throw new CustomerDataException($"Invalid customer data in '{path}': {ex.Message}");
        }
    }

    /// <summary>Walks up from <paramref name="startDir"/> looking for data/customers.json.</summary>
    public static string? FindDefaultDataPath(string startDir)
    {
        var dir = new DirectoryInfo(startDir);
        while (dir != null)
        {
            var candidate = Path.Combine(dir.FullName, "data", "customers.json");
            if (File.Exists(candidate)) return candidate;
            dir = dir.Parent;
        }
        return null;
    }

    private static JsonElement Prop(JsonElement e, string name, string where)
    {
        if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty(name, out var v))
            throw new CustomerDataException($"Missing '{name}' in {where}.");
        return v;
    }

    private static string Str(JsonElement e, string name, string where)
    {
        var v = Prop(e, name, where);
        if (v.ValueKind != JsonValueKind.String)
            throw new CustomerDataException($"'{name}' in {where} must be a string.");
        return v.GetString()!;
    }

    private static long Long(JsonElement e, string name, string where)
    {
        var v = Prop(e, name, where);
        if (v.ValueKind != JsonValueKind.Number || !v.TryGetInt64(out var n))
            throw new CustomerDataException($"'{name}' in {where} must be an integer.");
        return n;
    }

    private static long NonNegativeCents(JsonElement e, string where)
    {
        var n = Long(e, "amountCents", where);
        if (n < 0)
            throw new CustomerDataException($"'amountCents' in {where} must not be negative.");
        return n;
    }

    private static DateOnly DueDateOf(JsonElement invoice, string invoiceId)
    {
        var where = $"invoice {invoiceId}";
        var text = Str(invoice, "dueDate", where);
        if (!AsOfDate.TryParse(text, out var date))
            throw new CustomerDataException($"Invalid 'dueDate' '{text}' in {where}.");
        return date;
    }

    private static InvoiceStatus InvoiceStatusOf(string s) => s switch
    {
        "open" => InvoiceStatus.Open,
        "cancelled" => InvoiceStatus.Cancelled,
        _ => throw new CustomerDataException($"Unknown invoice status '{s}'."),
    };

    private static PaymentStatus PaymentStatusOf(string s) => s switch
    {
        "cleared" => PaymentStatus.Cleared,
        "pending" => PaymentStatus.Pending,
        _ => throw new CustomerDataException($"Unknown payment status '{s}'."),
    };
}
