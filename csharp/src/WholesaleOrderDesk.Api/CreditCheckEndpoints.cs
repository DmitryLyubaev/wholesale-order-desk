using System.Text.Json;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Api;

public static class CreditCheckEndpoints
{
    internal const int MaxLines = 100;

    private const string InvalidRequestMessage =
        "Body must be a JSON object with a string customerId, exactly one of a string orderTotal or a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate, an optional boolean allowPartial (with lines only), and an optional originalLines array of the same shape as lines (with lines only).";
    internal static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    public static void Map(WebApplication app, IReadOnlyList<Customer> customers, IReadOnlyList<Product> products,
        OrderStore store)
    {
        // Owed includes each customer's dispatched orders, so it is worked out per request, in one read transaction
        // (a single state of the file, no write lock), through the same balance code the checks use.
        app.MapGet("/api/customers", () => OrderEndpoints.Guard(() =>
        {
            var summaries = store.InReadTransaction(tx => customers.Select(c => new CustomerSummary(
                c.Id, c.Name, c.CreditLimitCents,
                CreditRules.BalanceOwedCents(CreditRules.WithDispatchedInvoices(c, tx.ReadOpenOrders(c.Id, null))),
                CreditRules.PendingPaymentsCents(c))).ToList());
            return Task.FromResult(Results.Json(summaries, Json));
        }));
        app.MapGet("/api/products", () => Results.Json(products, Json));

        // The customer's saved orders: a read transaction, so it takes no write lock.
        app.MapGet("/api/customers/{customerId}/orders", (string customerId) => OrderEndpoints.Guard(() =>
            Task.FromResult(FindCustomer(customers, customerId, out _) is { } notFound
                ? notFound
                : Results.Json(store.ListOrders(customerId), Json))));

        app.MapPost("/api/credit-checks", (HttpRequest request) => OrderEndpoints.Guard(async () =>
        {
            // Parsed by hand: model binding would answer with the framework's own 400/415.
            if (await TryReadRequest(request) is not { } body)
                return Error(400, "INVALID_REQUEST", InvalidRequestMessage);

            long cents = 0;
            PricingResult? priced = null;
            if (body.Lines is { } lines)
            {
                if (PriceLines(products, lines, out var pricedLines) is { } lineError) return lineError;
                priced = pricedLines;
                cents = priced.OrderTotalCents;
            }
            else if (!OrderTotal.TryParse(body.OrderTotal, out cents))
                return Error(400, "INVALID_ORDER_TOTAL",
                    "Order total must be a positive amount such as 2500 or 2500.01 (at most 999999999.99).");

            PricingResult? original = null;
            if (body.OriginalLines is { } originalLines)
            {
                if (PriceLines(products, originalLines, out var originalPriced, "original line") is { } originalError)
                    return originalError;
                original = originalPriced;
            }

            if (ResolveAsOf(body.AsOfDate, out var asOf) is { } dateError) return dateError;

            if (FindCustomer(customers, body.CustomerId, out var customer) is { } customerError)
                return customerError;

            // Every open order counts, read without a write transaction; a plain check leaves none out.
            var open = store.ReadOpenOrders(customer.Id, null);
            return Results.Json(priced is null
                ? CreditRules.Check(customer, cents, asOf, open)
                : original is null
                    ? CreditRules.CheckPricedOrder(customer, products, priced, asOf, body.AllowPartial, open)
                    : CreditRules.CheckAmendedOrder(customer, products, priced, original, asOf, body.AllowPartial, open),
                Json);
        }));
    }

    /// <summary>Reads the body as a JSON object and hands it to <paramref name="read"/>; null for any malformed body.</summary>
    internal static async Task<T?> ReadObject<T>(HttpRequest request, Func<JsonElement, T?> read) where T : class
    {
        try
        {
            using var doc = await JsonDocument.ParseAsync(request.Body);
            var root = doc.RootElement;
            return root.ValueKind == JsonValueKind.Object ? read(root) : null;
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException)
        {
            return null;
        }
    }

    internal static Task<CheckRequest?> TryReadRequest(HttpRequest request) => ReadObject(request, ReadCheckRequest);

    private static CheckRequest? ReadCheckRequest(JsonElement root)
    {
        if (!root.TryGetProperty("customerId", out var id) || id.ValueKind != JsonValueKind.String) return null;
        var hasTotal = root.TryGetProperty("orderTotal", out var total);
        var hasLines = root.TryGetProperty("lines", out var linesElement);
        if (hasTotal == hasLines) return null;
        string? orderTotal = null;
        List<OrderLineInput>? lines = null;
        if (hasTotal)
        {
            if (total.ValueKind != JsonValueKind.String) return null;
            orderTotal = total.GetString()!;
        }
        else
        {
            lines = ReadLines(linesElement);
            if (lines is null) return null;
        }
        List<OrderLineInput>? originalLines = null;
        if (root.TryGetProperty("originalLines", out var originalElement))
        {
            // Same shape as lines, and only with a lines order.
            if (hasTotal) return null;
            originalLines = ReadLines(originalElement);
            if (originalLines is null) return null;
        }
        // Only a real boolean, and only with a lines order.
        if (!TryReadOptions(root, out var allowPartial, out var asOf) || (hasTotal && root.TryGetProperty("allowPartial", out _)))
            return null;
        return new CheckRequest(id.GetString()!, orderTotal, lines, asOf, allowPartial, originalLines);
    }

    /// <summary>The optional allowPartial boolean and asOfDate string; false when either has the wrong type.</summary>
    internal static bool TryReadOptions(JsonElement root, out bool allowPartial, out string? asOf)
    {
        allowPartial = false;
        asOf = null;
        if (root.TryGetProperty("allowPartial", out var partial))
        {
            if (partial.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) return false;
            allowPartial = partial.ValueKind == JsonValueKind.True;
        }
        if (root.TryGetProperty("asOfDate", out var date))
        {
            if (date.ValueKind != JsonValueKind.String) return false;
            asOf = date.GetString()!;
        }
        return true;
    }

    internal static List<OrderLineInput>? ReadLines(JsonElement element)
    {
        if (element.ValueKind != JsonValueKind.Array) return null;
        var count = element.GetArrayLength();
        if (count is < 1 or > MaxLines) return null;
        var lines = new List<OrderLineInput>(count);
        foreach (var line in element.EnumerateArray())
        {
            if (line.ValueKind != JsonValueKind.Object) return null;
            if (!line.TryGetProperty("productId", out var product) || product.ValueKind != JsonValueKind.String) return null;
            if (!line.TryGetProperty("quantity", out var quantity) || quantity.ValueKind != JsonValueKind.String) return null;
            lines.Add(new OrderLineInput(product.GetString()!, quantity.GetString()!));
        }
        return lines;
    }

    /// <summary>Prices the lines; returns the 400 answer for a bad line, or null with <paramref name="priced"/> set.</summary>
    internal static IResult? PriceLines(IReadOnlyList<Product> products, IReadOnlyList<OrderLineInput> lines,
        out PricingResult priced, string lineName = "line")
    {
        priced = PricingRules.Price(products, lines);
        return priced.Error == PricingError.None ? null : LineError(priced, lineName);
    }

    /// <summary>The as-of date (today in UTC when absent); returns the 400 answer for a bad date, or null.</summary>
    internal static IResult? ResolveAsOf(string? text, out DateOnly asOf)
    {
        asOf = AsOfDate.TodayUtc();
        if (text is not null && !AsOfDate.TryParse(text, out asOf))
            return Error(400, "INVALID_AS_OF_DATE",
                "As-of date must be a real calendar date written YYYY-MM-DD, such as 2026-12-01.");
        return null;
    }

    internal static IResult? FindCustomer(IReadOnlyList<Customer> customers, string customerId, out Customer customer)
    {
        customer = customers.FirstOrDefault(c => c.Id == customerId)!;
        return customer is null ? Error(404, "CUSTOMER_NOT_FOUND", $"No customer with id '{customerId}'.") : null;
    }

    private static IResult LineError(PricingResult r, string lineName = "line")
    {
        var line = $"{lineName} {r.ErrorLine}";
        return r.Error switch
        {
            PricingError.InvalidQuantity => Error(400, "INVALID_QUANTITY",
                $"Quantity on {line} must be a whole number from 1 to 9999, and lines for the same product must add up to 9999 or less."),
            PricingError.UnknownProduct => Error(400, "UNKNOWN_PRODUCT", $"The product on {line} is not in the catalogue."),
            _ => Error(400, "INVALID_ORDER_TOTAL", "The order total must be at most 999999999.99."),
        };
    }

    internal static IResult Error(int status, string code, string message) =>
        Results.Json(new { error = new { code, message } }, Json, statusCode: status);

    internal sealed record CheckRequest(string CustomerId, string? OrderTotal,
        IReadOnlyList<OrderLineInput>? Lines, string? AsOfDate, bool AllowPartial,
        IReadOnlyList<OrderLineInput>? OriginalLines);

    private sealed record CustomerSummary(string Id, string Name, long CreditLimitCents,
        long BalanceOwedCents, long PendingPaymentsCents);
}
