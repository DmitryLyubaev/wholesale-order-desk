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
    private const string InvalidCancelMessage = "Body must be an empty JSON object.";
    private const string InvalidDispatchMessage = "Body must be a JSON object with an optional string asOfDate.";

    public static void Map(WebApplication app, IReadOnlyList<Customer> customers, IReadOnlyList<Product> products,
        OrderStore store, bool allowReset)
    {
        var json = CreditCheckEndpoints.Json;

        app.MapPost("/api/orders", (HttpRequest request) => Guard(async () =>
        {
            if (!IsJson(request)) return UnsupportedMediaType();
            // The credit check's own reading and validation, with the lines form required.
            var body = await CreditCheckEndpoints.TryReadRequest(request);
            if (body is not { Lines: { } lines } || body.OriginalLines is not null)
                return CreditCheckEndpoints.Error(400, "INVALID_REQUEST", InvalidSaveMessage);

            if (CreditCheckEndpoints.PriceLines(products, lines, out var priced) is { } lineError) return lineError;
            if (CreditCheckEndpoints.ResolveAsOf(body.AsOfDate, out var asOf) is { } dateError) return dateError;
            if (CreditCheckEndpoints.FindCustomer(customers, body.CustomerId, out var customer) is { } customerError)
                return customerError;

            // Open orders are read, the check runs and an approved order is written in one write transaction.
            var outcome = store.InWriteTransaction(tx =>
            {
                var result = CreditRules.CheckPricedOrder(customer, products, priced, asOf, body.AllowPartial,
                    tx.ReadOpenOrders(customer.Id, null));
                return IsSaved(result)
                    ? new OrderOutcome(tx.Save(customer.Id, result.OrderTotalCents, ToStored(result),
                        asOf.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)), true, result)
                    : new OrderOutcome(null, false, result);
            });
            return Results.Json(outcome, json, statusCode: outcome.Saved ? 201 : 200);
        }));

        app.MapPost("/api/orders/{id}/amendments", (string id, HttpRequest request) =>
            Guard(() => AmendOrPreview(id, request, write: true, customers, products, store)));

        // The same check as an amendment, answered without writing: a read transaction, and never saved.
        app.MapPost("/api/orders/{id}/amendment-checks", (string id, HttpRequest request) =>
            Guard(() => AmendOrPreview(id, request, write: false, customers, products, store)));

        app.MapPost("/api/orders/{id}/cancellation", (string id, HttpRequest request) => Guard(async () =>
        {
            if (!IsJson(request)) return UnsupportedMediaType();
            if (await CreditCheckEndpoints.ReadObject(request, ReadCancelRequest) is null)
                return CreditCheckEndpoints.Error(400, "INVALID_REQUEST", InvalidCancelMessage);
            if (!OrderStore.TryParseOrderId(id, out var orderId)) return NotFound();
            return store.Cancel(orderId, out var order) switch
            {
                CancelResult.Cancelled => Results.Json(order, json),
                CancelResult.AlreadyCancelled => OrderCancelled(),
                CancelResult.Dispatched => OrderDispatched(),
                _ => NotFound(),
            };
        }));

        // The order's state and the dispatched quantities are read, and the dispatch written, in one write transaction,
        // so two dispatches that each fit cannot together ship more than the warehouse holds.
        app.MapPost("/api/orders/{id}/dispatch", (string id, HttpRequest request) => Guard(async () =>
        {
            if (!IsJson(request)) return UnsupportedMediaType();
            if (await CreditCheckEndpoints.ReadObject(request, ReadDispatchRequest) is not { } body)
                return CreditCheckEndpoints.Error(400, "INVALID_REQUEST", InvalidDispatchMessage);
            if (CreditCheckEndpoints.ResolveAsOf(body.AsOfDate, out var dispatchDate) is { } dateError) return dateError;
            if (!OrderStore.TryParseOrderId(id, out var orderId)) return NotFound();
            return store.InWriteTransaction(tx =>
            {
                var result = tx.Dispatch(orderId, dispatchDate, products, out var order, out var message);
                return result switch
                {
                    DispatchResult.Dispatched => Results.Json(order, json),
                    DispatchResult.NotFound => NotFound(),
                    DispatchResult.Cancelled => OrderCancelled(),
                    DispatchResult.AlreadyDispatched => OrderDispatched(),
                    DispatchResult.BeforeOrderDate =>
                        CreditCheckEndpoints.Error(409, "DISPATCH_BEFORE_ORDER_DATE", message),
                    _ => CreditCheckEndpoints.Error(409, "NOT_ENOUGH_STOCK", message),
                };
            });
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

    private static async Task<IResult> AmendOrPreview(string id, HttpRequest request, bool write,
        IReadOnlyList<Customer> customers, IReadOnlyList<Product> products, OrderStore store)
    {
        if (!IsJson(request)) return UnsupportedMediaType();
        if (await CreditCheckEndpoints.ReadObject(request, ReadAmendRequest) is not { } body)
            return CreditCheckEndpoints.Error(400, "INVALID_REQUEST", InvalidAmendMessage);

        if (CreditCheckEndpoints.PriceLines(products, body.Lines, out var priced) is { } lineError) return lineError;
        if (CreditCheckEndpoints.ResolveAsOf(body.AsOfDate, out var asOf) is { } dateError) return dateError;

        if (!OrderStore.TryParseOrderId(id, out var orderId)) return NotFound();

        // The order is loaded, open orders read (leaving the order itself out), the check run and, for an amendment,
        // an approved one written in one transaction, so the original is the order as stored at that moment.
        // A preview runs the same steps in a read transaction and never writes.
        Func<OrderTransaction, IResult> work = tx =>
        {
            var order = tx.Load(orderId);
            if (order is null) return NotFound();
            if (order.Cancelled) return OrderCancelled();
            if (order.DispatchDate is not null) return OrderDispatched();
            if (CreditCheckEndpoints.FindCustomer(customers, order.CustomerId, out var customer) is { } customerError)
                return customerError;

            // The stored lines, priced as the original with the existing pricing function.
            var original = PricingRules.Price(products, order.Lines
                .Select(l => new OrderLineInput(l.ProductId, l.Quantity.ToString(CultureInfo.InvariantCulture))).ToList());
            if (original.Error != PricingError.None) return StorageError();

            var result = CreditRules.CheckAmendedOrder(customer, products, priced, original, asOf, body.AllowPartial,
                tx.ReadOpenOrders(customer.Id, order.OrderId));
            var saved = write && IsSaved(result);
            if (saved) tx.Replace(order.OrderId, result.OrderTotalCents, ToStored(result));
            return Results.Json(new OrderOutcome(order.OrderId, saved, result), CreditCheckEndpoints.Json);
        };
        return write ? store.InWriteTransaction(work) : store.InReadTransaction(work);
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

    private sealed record CancelRequest;

    /// <summary>A cancellation carries nothing: the body is an object with no fields.</summary>
    private static CancelRequest? ReadCancelRequest(JsonElement root) =>
        root.EnumerateObject().Any() ? null : new CancelRequest();

    private sealed record DispatchRequest(string? AsOfDate);

    /// <summary>A dispatch carries an object with at most a string asOfDate.</summary>
    private static DispatchRequest? ReadDispatchRequest(JsonElement root)
    {
        string? asOf = null;
        foreach (var property in root.EnumerateObject())
        {
            if (property.Name != "asOfDate" || property.Value.ValueKind != JsonValueKind.String) return null;
            asOf = property.Value.GetString()!;
        }
        return new DispatchRequest(asOf);
    }

    /// <summary>
    /// Save, amend, preview, cancel and dispatch take only a body whose media type is application/json: the text before the first ';',
    /// trimmed, in any case. Parameters (such as charset) are not read, as in the Rust API. A missing header is not JSON.
    /// </summary>
    private static bool IsJson(HttpRequest request) =>
        request.ContentType is { } type
        && type.Split(';')[0].Trim().Equals("application/json", StringComparison.OrdinalIgnoreCase);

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

    private static IResult OrderCancelled() =>
        CreditCheckEndpoints.Error(409, "ORDER_CANCELLED", "That order is cancelled.");

    private static IResult OrderDispatched() =>
        CreditCheckEndpoints.Error(409, "ORDER_DISPATCHED", "That order is dispatched.");

    private static IResult UnsupportedMediaType() =>
        CreditCheckEndpoints.Error(415, "UNSUPPORTED_MEDIA_TYPE", "Content-Type must be application/json.");

    private static IResult StorageError() =>
        CreditCheckEndpoints.Error(500, "STORAGE_ERROR", "The order store could not be read or written.");

    /// <summary>Answers 500 STORAGE_ERROR when the order store cannot be read or written.</summary>
    internal static async Task<IResult> Guard(Func<Task<IResult>> handler)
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
