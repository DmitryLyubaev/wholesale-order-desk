using System.Text.Json;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Api;

public static class CreditCheckEndpoints
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    public static void Map(WebApplication app, IReadOnlyList<Customer> customers)
    {
        var summaries = customers.Select(c => new CustomerSummary(
            c.Id, c.Name, c.CreditLimitCents,
            CreditRules.BalanceOwedCents(c), CreditRules.PendingPaymentsCents(c))).ToList();

        app.MapGet("/api/customers", () => Results.Json(summaries, Json));

        app.MapPost("/api/credit-checks", async (HttpRequest request) =>
        {
            // Parsed by hand: model binding would answer with the framework's own 400/415.
            if (await TryReadRequest(request) is not { } body)
                return Error(400, "INVALID_REQUEST",
                    "Body must be a JSON object with string fields customerId and orderTotal.");

            if (!OrderTotal.TryParse(body.OrderTotal, out var cents))
                return Error(400, "INVALID_ORDER_TOTAL",
                    "Order total must be a positive amount such as 2500 or 2500.01 (at most 999999999.99).");

            var customer = customers.FirstOrDefault(c => c.Id == body.CustomerId);
            if (customer is null)
                return Error(404, "CUSTOMER_NOT_FOUND", $"No customer with id '{body.CustomerId}'.");

            return Results.Json(CreditRules.Check(customer, cents, AsOfDate.TodayUtc()), Json);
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
            if (!root.TryGetProperty("orderTotal", out var total) || total.ValueKind != JsonValueKind.String) return null;
            return new CheckRequest(id.GetString()!, total.GetString()!);
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException)
        {
            return null;
        }
    }

    private static IResult Error(int status, string code, string message) =>
        Results.Json(new { error = new { code, message } }, Json, statusCode: status);

    private sealed record CheckRequest(string CustomerId, string OrderTotal);

    private sealed record CustomerSummary(string Id, string Name, long CreditLimitCents,
        long BalanceOwedCents, long PendingPaymentsCents);
}
