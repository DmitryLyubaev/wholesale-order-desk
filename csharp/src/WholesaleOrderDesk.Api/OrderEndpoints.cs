using System.Globalization;
using System.Text.Json;
using Microsoft.Data.Sqlite;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Api;

public sealed record OrderOutcome(long? OrderId, bool Saved, CreditCheckResult Result);

public static class OrderEndpoints
{
    private const string InvalidSaveMessage =
        "Body must be a JSON object with a string customerId, a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate and an optional boolean allowPartial.";
    private const string InvalidAmendMessage =
        "Body must be a JSON object with a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate and an optional boolean allowPartial.";

    public static void Map(WebApplication app, IReadOnlyList<Customer> customers, IReadOnlyList<Product> products,
        OrderStore store, bool allowReset)
    {
        var json = CreditCheckEndpoints.Json;

        app.MapPost("/api/orders", (HttpRequest request) => Guard(async () =>
        {
            // The credit check's own reading and validation, with the lines form required.
            var body = await CreditCheckEndpoints.TryReadRequest(request);
            if (body is not { Lines: { } lines } || body.OriginalLines is not null)
                return CreditCheckEndpoints.Error(400, "INVALID_REQUEST", InvalidSaveMessage);

            if (CreditCheckEndpoints.PriceLines(products, lines, out var priced) is { } lineError) return lineError;
            if (CreditCheckEndpoints.ResolveAsOf(body.AsOfDate, out var asOf) is { } dateError) return dateError;
            if (CreditCheckEndpoints.FindCustomer(customers, body.CustomerId, out var customer) is { } customerError)
                return customerError;

            var result = CreditRules.CheckPricedOrder(customer, products, priced, asOf, body.AllowPartial);
            var saved = IsSaved(result);
            if (!saved) return Results.Json(new OrderOutcome(null, false, result), json);
            var orderId = store.Save(customer.Id, result.OrderTotalCents, ToStored(result));
            return Results.Json(new OrderOutcome(orderId, true, result), json, statusCode: 201);
        }));

        app.MapPost("/api/orders/{id}/amendments", (string id, HttpRequest request) => Guard(async () =>
        {
            if (await CreditCheckEndpoints.ReadObject(request, ReadAmendRequest) is not { } body)
                return CreditCheckEndpoints.Error(400, "INVALID_REQUEST", InvalidAmendMessage);

            if (CreditCheckEndpoints.PriceLines(products, body.Lines, out var priced) is { } lineError) return lineError;
            if (CreditCheckEndpoints.ResolveAsOf(body.AsOfDate, out var asOf) is { } dateError) return dateError;

            var order = OrderStore.TryParseOrderId(id, out var orderId) ? store.Load(orderId) : null;
            if (order is null) return NotFound();
            if (CreditCheckEndpoints.FindCustomer(customers, order.CustomerId, out var customer) is { } customerError)
                return customerError;

            // The stored lines, priced as the original with the existing pricing function.
            var original = PricingRules.Price(products, order.Lines
                .Select(l => new OrderLineInput(l.ProductId, l.Quantity.ToString(CultureInfo.InvariantCulture))).ToList());
            if (original.Error != PricingError.None) return StorageError();

            var result = CreditRules.CheckAmendedOrder(customer, products, priced, original, asOf, body.AllowPartial);
            var saved = IsSaved(result);
            if (saved) store.Replace(order.OrderId, result.OrderTotalCents, ToStored(result));
            return Results.Json(new OrderOutcome(order.OrderId, saved, result), json);
        }));

        app.MapGet("/api/orders/{id}", (string id) => Guard(() =>
        {
            var order = OrderStore.TryParseOrderId(id, out var orderId) ? store.Load(orderId) : null;
            return Task.FromResult(order is null ? NotFound() : Results.Json(order, json));
        }));

        // Always registered, so nothing else (such as the static files) answers this route.
        app.MapPost("/api/test/reset", () => Guard(() =>
        {
            if (!allowReset) return Task.FromResult(Results.NotFound());
            store.Reset();
            return Task.FromResult(Results.NoContent());
        }));
    }

    private sealed record AmendRequest(IReadOnlyList<OrderLineInput> Lines, string? AsOfDate, bool AllowPartial);

    private static AmendRequest? ReadAmendRequest(JsonElement root)
    {
        // The stored order supplies the customer; a total or original lines make no sense here.
        if (root.TryGetProperty("customerId", out _) || root.TryGetProperty("orderTotal", out _)
            || root.TryGetProperty("originalLines", out _)) return null;
        if (!root.TryGetProperty("lines", out var linesElement)) return null;
        if (CreditCheckEndpoints.ReadLines(linesElement) is not { } lines) return null;
        if (!CreditCheckEndpoints.TryReadOptions(root, out var allowPartial, out var asOf)) return null;
        return new AmendRequest(lines, asOf, allowPartial);
    }

    /// <summary>Only an approved check is stored (save) or replaces the stored order (amend).</summary>
    private static bool IsSaved(CreditCheckResult result)
    {
        var saved = result.Decision == "approve";
        return saved;
    }

    private static List<StoredLine> ToStored(CreditCheckResult result) =>
        result.Lines!.Select(l => new StoredLine(l.ProductId, l.Quantity)).ToList();

    private static IResult NotFound() =>
        CreditCheckEndpoints.Error(404, "ORDER_NOT_FOUND", "No saved order with that number.");

    private static IResult StorageError() =>
        CreditCheckEndpoints.Error(500, "STORAGE_ERROR", "The order store could not be read or written.");

    private static async Task<IResult> Guard(Func<Task<IResult>> handler)
    {
        try
        {
            return await handler();
        }
        catch (Exception e) when (e is SqliteException or OverflowException or InvalidCastException)
        {
            return StorageError();
        }
    }
}
