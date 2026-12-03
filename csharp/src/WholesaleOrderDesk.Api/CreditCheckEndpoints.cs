using System.Text.Json;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Api;

public static class CreditCheckEndpoints
{
    private const int MaxLines = 100;

    private const string InvalidRequestMessage =
        "Body must be a JSON object with a string customerId, exactly one of a string orderTotal or a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate, an optional boolean allowPartial (with lines only), and an optional originalLines array of the same shape as lines (with lines only).";
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    public static void Map(WebApplication app, IReadOnlyList<Customer> customers, IReadOnlyList<Product> products)
    {
        var summaries = customers.Select(c => new CustomerSummary(
            c.Id, c.Name, c.CreditLimitCents,
            CreditRules.BalanceOwedCents(c), CreditRules.PendingPaymentsCents(c))).ToList();

        app.MapGet("/api/customers", () => Results.Json(summaries, Json));
        app.MapGet("/api/products", () => Results.Json(products, Json));

        app.MapPost("/api/credit-checks", async (HttpRequest request) =>
        {
            // Parsed by hand: model binding would answer with the framework's own 400/415.
            if (await TryReadRequest(request) is not { } body)
                return Error(400, "INVALID_REQUEST", InvalidRequestMessage);

            long cents = 0;
            PricingResult? priced = null;
            if (body.Lines is { } lines)
            {
                priced = PricingRules.Price(products, lines);
                if (priced.Error != PricingError.None)
                    return LineError(priced);
                cents = priced.OrderTotalCents;
            }
            else if (!OrderTotal.TryParse(body.OrderTotal, out cents))
                return Error(400, "INVALID_ORDER_TOTAL",
                    "Order total must be a positive amount such as 2500 or 2500.01 (at most 999999999.99).");

            PricingResult? original = null;
            if (body.OriginalLines is { } originalLines)
            {
                original = PricingRules.Price(products, originalLines);
                if (original.Error != PricingError.None)
                    return LineError(original, "original line");
            }

            var asOf = AsOfDate.TodayUtc();
            if (body.AsOfDate is not null && !AsOfDate.TryParse(body.AsOfDate, out asOf))
                return Error(400, "INVALID_AS_OF_DATE",
                    "As-of date must be a real calendar date written YYYY-MM-DD, such as 2026-12-01.");

            var customer = customers.FirstOrDefault(c => c.Id == body.CustomerId);
            if (customer is null)
                return Error(404, "CUSTOMER_NOT_FOUND", $"No customer with id '{body.CustomerId}'.");

            return Results.Json(priced is null
                ? CreditRules.Check(customer, cents, asOf)
                : original is null
                    ? CreditRules.CheckPricedOrder(customer, products, priced, asOf, body.AllowPartial)
                    : CreditRules.CheckAmendedOrder(customer, products, priced, original, asOf, body.AllowPartial), Json);
        });
    }

    private static async Task<CheckRequest?> TryReadRequest(HttpRequest request)
    {
        try
        {
            using var doc = await JsonDocument.ParseAsync(request.Body);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return null;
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
            var allowPartial = false;
            if (root.TryGetProperty("allowPartial", out var partial))
            {
                // Only a real boolean, and only with a lines order.
                if (partial.ValueKind is not (JsonValueKind.True or JsonValueKind.False) || hasTotal) return null;
                allowPartial = partial.ValueKind == JsonValueKind.True;
            }
            string? asOf = null;
            if (root.TryGetProperty("asOfDate", out var date))
            {
                if (date.ValueKind != JsonValueKind.String) return null;
                asOf = date.GetString()!;
            }
            return new CheckRequest(id.GetString()!, orderTotal, lines, asOf, allowPartial, originalLines);
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException)
        {
            return null;
        }
    }

    private static List<OrderLineInput>? ReadLines(JsonElement element)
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

    private static IResult Error(int status, string code, string message) =>
        Results.Json(new { error = new { code, message } }, Json, statusCode: status);

    private sealed record CheckRequest(string CustomerId, string? OrderTotal,
        IReadOnlyList<OrderLineInput>? Lines, string? AsOfDate, bool AllowPartial,
        IReadOnlyList<OrderLineInput>? OriginalLines);

    private sealed record CustomerSummary(string Id, string Name, long CreditLimitCents,
        long BalanceOwedCents, long PendingPaymentsCents);
}
