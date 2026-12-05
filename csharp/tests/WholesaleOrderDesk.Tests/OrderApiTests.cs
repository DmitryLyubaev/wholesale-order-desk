using System.Net;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Mvc.Testing;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public sealed class OrderFactory : WebApplicationFactory<Program>
{
    private readonly bool _allowReset;
    public string DbPath { get; } = Path.Combine(Path.GetTempPath(), $"wod-api-{Guid.NewGuid():N}.db");

    public OrderFactory() : this(true) { }

    internal OrderFactory(bool allowReset) => _allowReset = allowReset;

    protected override void ConfigureWebHost(Microsoft.AspNetCore.Hosting.IWebHostBuilder builder)
    {
        var data = CustomerStore.FindDefaultDataPath(AppContext.BaseDirectory)
            ?? throw new InvalidOperationException("data/customers.json not found");
        builder.UseSetting("data", data);
        builder.UseSetting("db", DbPath);
        if (_allowReset) builder.UseSetting("allow-reset", "true");
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);
        foreach (var file in new[] { DbPath, DbPath + "-journal" })
            if (File.Exists(file)) File.Delete(file);
    }
}

internal static class OrderHttp
{
    public static Task<HttpResponseMessage> Post(this HttpClient c, string url, string body = "") =>
        c.PostAsync(url, new StringContent(body, Encoding.UTF8, "application/json"));

    public static string ErrorCode(string json)
    {
        using var doc = JsonDocument.Parse(json);
        return doc.RootElement.GetProperty("error").GetProperty("code").GetString()!;
    }
}

public class OrderApiTests : IClassFixture<OrderFactory>
{
    private const string InvalidSave =
        "Body must be a JSON object with a string customerId, a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate and an optional boolean allowPartial.";
    private const string InvalidAmend =
        "Body must be a JSON object with a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate and an optional boolean allowPartial.";

    private readonly HttpClient _client;
    private readonly OrderFactory _factory;

    public OrderApiTests(OrderFactory factory)
    {
        _factory = factory;
        _client = factory.CreateClient();
        Assert.Equal(HttpStatusCode.NoContent, _client.Post("/api/test/reset").Result.StatusCode);
    }

    private static string Lines(string product, int qty) => $$"""[{"productId":"{{product}}","quantity":"{{qty}}"}]""";

    private Task<HttpResponseMessage> Save(string lines) =>
        _client.Post("/api/orders", $$"""{"customerId":"C002","lines":{{lines}},"asOfDate":"2026-12-01"}""");

    private Task<HttpResponseMessage> Amend(string id, string lines) =>
        _client.Post($"/api/orders/{id}/amendments", $$"""{"lines":{{lines}},"asOfDate":"2026-12-01"}""");

    private Task<HttpResponseMessage> Preview(string id, string lines, bool allowPartial = false) =>
        _client.Post($"/api/orders/{id}/amendment-checks",
            $$"""{"lines":{{lines}},"asOfDate":"2026-12-01"{{(allowPartial ? ",\"allowPartial\":true" : "")}}}""");

    private Task<HttpResponseMessage> AmendPartial(string id, string lines) =>
        _client.Post($"/api/orders/{id}/amendments", $$"""{"lines":{{lines}},"asOfDate":"2026-12-01","allowPartial":true}""");

    private static async Task<string> ResultOf(HttpResponseMessage resp)
    {
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.GetProperty("result").GetRawText();
    }

    private Task<HttpResponseMessage> Read(string id) => _client.GetAsync($"/api/orders/{id}");

    private async Task AssertOrder(long id, long total, string expectedLines, bool cancelled = false, string? dispatchDate = null)
    {
        var resp = await Read(id.ToString());
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.Equal($$"""{"orderId":{{id}},"customerId":"C002","orderTotalCents":{{total}},"cancelled":{{(cancelled ? "true" : "false")}},"dispatchDate":{{(dispatchDate is null ? "null" : $"\"{dispatchDate}\"")}},"lines":{{expectedLines}}}""",
            await resp.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task ApprovedSaveIs201AndReadsBack()
    {
        var resp = await Save(Lines("P001", 20));
        Assert.Equal(HttpStatusCode.Created, resp.StatusCode);
        Assert.StartsWith("""{"orderId":1,"saved":true,"result":{"customerId":"C002",""",
            await resp.Content.ReadAsStringAsync());
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""");
    }

    [Fact]
    public async Task HeldSaveIsNotStored()
    {
        var resp = await Save(Lines("P005", 1));
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.StartsWith("""{"orderId":null,"saved":false,""", await resp.Content.ReadAsStringAsync());
        var read = await Read("1");
        Assert.Equal(HttpStatusCode.NotFound, read.StatusCode);
        Assert.Equal("ORDER_NOT_FOUND", OrderHttp.ErrorCode(await read.Content.ReadAsStringAsync()));
    }

    [Fact]
    public async Task SplitLinesStaySplitAndNumbersCount()
    {
        await Save(Lines("P001", 20));
        var resp = await Save("""[{"productId":"P001","quantity":"12"},{"productId":"P001","quantity":"8"},{"productId":"P003","quantity":"5"}]""");
        Assert.StartsWith("""{"orderId":2,"saved":true,""", await resp.Content.ReadAsStringAsync());
        await AssertOrder(2, 30995,
            """[{"productId":"P001","quantity":12},{"productId":"P001","quantity":8},{"productId":"P003","quantity":5}]""");
    }

    [Fact]
    public async Task AmendedCutIsSaved()
    {
        await Save(Lines("P001", 30));
        var resp = await Amend("1", Lines("P001", 20));
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.StartsWith("""{"orderId":1,"saved":true,"result":""", await resp.Content.ReadAsStringAsync());
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""");
    }

    [Fact]
    public async Task HeldAmendmentLeavesTheOrder()
    {
        await Save(Lines("P001", 20));
        var resp = await Amend("1", Lines("P005", 1));
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.StartsWith("""{"orderId":1,"saved":false,"result":""", await resp.Content.ReadAsStringAsync());
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""");
    }

    [Fact]
    public async Task AmendmentValidationOrder()
    {
        await Save(Lines("P001", 20));
        foreach (var id in new[] { "1", "9" })
        {
            var resp = await Amend(id, Lines("P001", 0));
            Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
            Assert.Equal("INVALID_QUANTITY", OrderHttp.ErrorCode(await resp.Content.ReadAsStringAsync()));
        }
        var date = await _client.Post("/api/orders/9/amendments",
            $$"""{"lines":{{Lines("P001", 20)}},"asOfDate":"2026-02-30"}""");
        Assert.Equal(HttpStatusCode.BadRequest, date.StatusCode);
        Assert.Equal("INVALID_AS_OF_DATE", OrderHttp.ErrorCode(await date.Content.ReadAsStringAsync()));
        var missing = await Amend("9", Lines("P001", 20));
        Assert.Equal(HttpStatusCode.NotFound, missing.StatusCode);
        Assert.Equal("ORDER_NOT_FOUND", OrderHttp.ErrorCode(await missing.Content.ReadAsStringAsync()));
    }

    [Fact]
    public async Task PreviewAnswersAsTheAmendmentAndWritesNothing()
    {
        await Save(Lines("P001", 55));
        var preview = await Preview("1", Lines("P001", 58));
        Assert.Equal(HttpStatusCode.OK, preview.StatusCode);
        var previewText = await preview.Content.ReadAsStringAsync();
        Assert.StartsWith("""{"orderId":1,"saved":false,"result":""", previewText);
        await AssertOrder(1, 49500, """[{"productId":"P001","quantity":55}]""");

        var amend = await Amend("1", Lines("P001", 58));
        Assert.Equal(HttpStatusCode.OK, amend.StatusCode);
        var amendText = await amend.Content.ReadAsStringAsync();
        Assert.StartsWith("""{"orderId":1,"saved":true,"result":""", amendText);
        Assert.Equal(await ResultOf(amend), await ResultOf(preview));
        Assert.Contains(await ResultOf(preview), amendText);
    }

    [Fact]
    public async Task HeldPreviewWritesNothing()
    {
        await Save(Lines("P003", 140));
        var resp = await Preview("1", Lines("P003", 160));
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        var text = await resp.Content.ReadAsStringAsync();
        Assert.StartsWith("""{"orderId":1,"saved":false,"result":""", text);
        Assert.Contains("Held: order exceeds available credit of $3,000.00 by $198.40. The amendment adds $399.80.", text);
        await AssertOrder(1, 279860, """[{"productId":"P003","quantity":140}]""");
    }

    [Fact]
    public async Task PreviewWithAllowPartialMatchesTheAmendment()
    {
        await Save(Lines("P001", 40));
        var preview = await Preview("1", Lines("P001", 61), allowPartial: true);
        Assert.Equal(HttpStatusCode.OK, preview.StatusCode);
        await AssertOrder(1, 42000, """[{"productId":"P001","quantity":40}]""");
        var amend = await AmendPartial("1", Lines("P001", 61));
        Assert.Equal(HttpStatusCode.OK, amend.StatusCode);
        Assert.Equal(await ResultOf(amend), await ResultOf(preview));
    }

    [Theory]
    [InlineData("""{"customerId":"C002","lines":[{"productId":"P001","quantity":"20"}]}""")]
    [InlineData("""{"lines":[{"productId":"P001","quantity":"20"}],"orderTotal":"100.00"}""")]
    [InlineData("""{"lines":[{"productId":"P001","quantity":"20"}],"originalLines":[{"productId":"P001","quantity":"20"}]}""")]
    [InlineData("""{"asOfDate":"2026-12-01"}""")]
    public async Task PreviewInvalidShapeIs400(string body)
    {
        await Save(Lines("P001", 20));
        await AssertError(await _client.Post("/api/orders/1/amendment-checks", body), HttpStatusCode.BadRequest,
            "INVALID_REQUEST", InvalidAmend);
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""");
    }

    [Theory]
    [InlineData("abc")]
    [InlineData("0")]
    [InlineData("9")]
    public async Task PreviewOfBadOrMissingNumberIs404(string id)
    {
        await Save(Lines("P001", 20));
        await AssertError(await Preview(id, Lines("P001", 15)), HttpStatusCode.NotFound, "ORDER_NOT_FOUND");
    }

    [Fact]
    public async Task PreviewOfCancelledOrderIs409AndBadQuantityStill400()
    {
        await Save(Lines("P001", 20));
        await Cancel("1");
        await AssertError(await Preview("1", Lines("P001", 15)), HttpStatusCode.Conflict, "ORDER_CANCELLED", Cancelled);
        await AssertError(await Preview("1", Lines("P001", 0)), HttpStatusCode.BadRequest, "INVALID_QUANTITY");
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""", cancelled: true);
    }

    [Fact]
    public async Task PreviewTakesNoWriteLock()
    {
        await Save(Lines("P001", 20));
        using var blocker = new Microsoft.Data.Sqlite.SqliteConnection($"Data Source={_factory.DbPath};Pooling=False");
        blocker.Open();
        try
        {
            using (var begin = blocker.CreateCommand())
            {
                begin.CommandText = "BEGIN IMMEDIATE";
                begin.ExecuteNonQuery();
            }
            var watch = System.Diagnostics.Stopwatch.StartNew();
            var resp = await Preview("1", Lines("P001", 15));
            watch.Stop();
            Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
            Assert.True(watch.Elapsed < TimeSpan.FromSeconds(2), $"preview took {watch.Elapsed}");
        }
        finally
        {
            using var rollback = blocker.CreateCommand();
            rollback.CommandText = "ROLLBACK";
            rollback.ExecuteNonQuery();
        }
    }

    [Fact]
    public async Task ListAnswersTheCustomersOrdersNewestFirst()
    {
        Assert.Equal(HttpStatusCode.Created, (await Save(Lines("P001", 20))).StatusCode);
        // An order from an older file: no date.
        using (var connection = new Microsoft.Data.Sqlite.SqliteConnection($"Data Source={_factory.DbPath};Pooling=False"))
        {
            connection.Open();
            using var command = connection.CreateCommand();
            command.CommandText =
                "INSERT INTO orders (order_id, customer_id, order_total_cents, order_date) VALUES (9, 'C002', 9995, NULL);" +
                "INSERT INTO order_lines VALUES (9, 1, 'P003', 5);";
            command.ExecuteNonQuery();
        }
        var resp = await _client.GetAsync("/api/customers/C002/orders");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.Equal(
            """[{"orderId":1,"orderDate":"2026-12-01","cancelled":false,"dispatchDate":null,"orderTotalCents":21000,"lines":[{"productId":"P001","quantity":20}]},""" +
            """{"orderId":9,"orderDate":null,"cancelled":false,"dispatchDate":null,"orderTotalCents":9995,"lines":[{"productId":"P003","quantity":5}]}]""",
            await resp.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task ListOfUnknownCustomerIs404()
    {
        foreach (var id in new[] { "C099", "c002" })
            await AssertError(await _client.GetAsync($"/api/customers/{id}/orders"), HttpStatusCode.NotFound,
                "CUSTOMER_NOT_FOUND", $"No customer with id '{id}'.");
    }

    [Fact]
    public async Task ListOfCustomerWithNoOrdersIsEmpty()
    {
        var resp = await _client.GetAsync("/api/customers/C003/orders");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.Equal("[]", await resp.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task ListTakesNoWriteLock()
    {
        await Save(Lines("P001", 20));
        using var blocker = new Microsoft.Data.Sqlite.SqliteConnection($"Data Source={_factory.DbPath};Pooling=False");
        blocker.Open();
        try
        {
            using (var begin = blocker.CreateCommand())
            {
                begin.CommandText = "BEGIN IMMEDIATE";
                begin.ExecuteNonQuery();
            }
            var watch = System.Diagnostics.Stopwatch.StartNew();
            var resp = await _client.GetAsync("/api/customers/C002/orders");
            watch.Stop();
            Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
            Assert.True(watch.Elapsed < TimeSpan.FromSeconds(2), $"list took {watch.Elapsed}");
        }
        finally
        {
            using var rollback = blocker.CreateCommand();
            rollback.CommandText = "ROLLBACK";
            rollback.ExecuteNonQuery();
        }
    }

    [Fact]
    public async Task SaveErrorsStoreNothing()
    {
        var unknown = await _client.Post("/api/orders",
            $$"""{"customerId":"C999","lines":{{Lines("P001", 20)}},"asOfDate":"2026-12-01"}""");
        Assert.Equal(HttpStatusCode.NotFound, unknown.StatusCode);
        Assert.Equal("CUSTOMER_NOT_FOUND", OrderHttp.ErrorCode(await unknown.Content.ReadAsStringAsync()));
        var product = await Save(Lines("P999", 1));
        Assert.Equal("UNKNOWN_PRODUCT", OrderHttp.ErrorCode(await product.Content.ReadAsStringAsync()));
        Assert.Equal(HttpStatusCode.NotFound, (await Read("1")).StatusCode);
    }

    [Theory]
    [InlineData("""{"customerId":"C002","orderTotal":"100.00","asOfDate":"2026-12-01"}""")]
    [InlineData("""{"customerId":"C002","lines":[{"productId":"P001","quantity":"20"}],"originalLines":[{"productId":"P001","quantity":"20"}]}""")]
    [InlineData("""{"customerId":"C002","orderTotal":"100.00","lines":[{"productId":"P001","quantity":"0"}]}""")]
    [InlineData("""{"customerId":"C002","orderTotal":"100.00"}""")]
    [InlineData("""{"customerId":"C002","asOfDate":"2026-12-01"}""")]
    [InlineData("""{"customerId":"C002","orderTotal":"100.00","lines":[{"productId":"P001","quantity":"20"}]}""")]
    [InlineData("not json")]
    public async Task InvalidSaveShapeIs400AndStoresNothing(string body)
    {
        var resp = await _client.Post("/api/orders", body);
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        var text = await resp.Content.ReadAsStringAsync();
        Assert.Equal("INVALID_REQUEST", OrderHttp.ErrorCode(text));
        using var doc = JsonDocument.Parse(text);
        Assert.Equal(InvalidSave, doc.RootElement.GetProperty("error").GetProperty("message").GetString());
        Assert.Equal(HttpStatusCode.NotFound, (await Read("1")).StatusCode);
    }

    [Theory]
    [InlineData("""{"customerId":"C002","lines":[{"productId":"P001","quantity":"20"}]}""")]
    [InlineData("""{"lines":[{"productId":"P001","quantity":"20"}],"orderTotal":"100.00"}""")]
    [InlineData("""{"lines":[{"productId":"P001","quantity":"20"}],"originalLines":[{"productId":"P001","quantity":"20"}]}""")]
    [InlineData("""{"customerId":"C002","lines":[{"productId":"P001","quantity":"0"}]}""")]
    [InlineData("""{"asOfDate":"2026-12-01"}""")]
    public async Task InvalidAmendShapeIs400(string body)
    {
        await Save(Lines("P001", 20));
        var resp = await _client.Post("/api/orders/1/amendments", body);
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        var text = await resp.Content.ReadAsStringAsync();
        Assert.Equal("INVALID_REQUEST", OrderHttp.ErrorCode(text));
        using var doc = JsonDocument.Parse(text);
        Assert.Equal(InvalidAmend, doc.RootElement.GetProperty("error").GetProperty("message").GetString());
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""");
    }

    [Theory]
    [InlineData("0")]
    [InlineData("0000000001")]
    [InlineData("abc")]
    [InlineData("%2B1")]
    public async Task BadOrderNumbersAre404(string id)
    {
        await Save(Lines("P001", 20));
        var resp = await Read(id);
        Assert.Equal(HttpStatusCode.NotFound, resp.StatusCode);
        Assert.Equal("ORDER_NOT_FOUND", OrderHttp.ErrorCode(await resp.Content.ReadAsStringAsync()));
    }

    [Fact]
    public async Task LeadingZerosReadTheOrder()
    {
        await Save(Lines("P001", 20));
        Assert.Equal(HttpStatusCode.OK, (await Read("001")).StatusCode);
    }

    [Fact]
    public async Task ResetIs204AndEmpty()
    {
        await Save(Lines("P001", 20));
        var resp = await _client.Post("/api/test/reset");
        Assert.Equal(HttpStatusCode.NoContent, resp.StatusCode);
        Assert.Equal("", await resp.Content.ReadAsStringAsync());
        Assert.Equal(HttpStatusCode.NotFound, (await Read("1")).StatusCode);
    }

    private const string Cancelled = "That order is cancelled.";
    private const string UnsupportedMediaType = "Content-Type must be application/json.";
    private const string InvalidCancel = "Body must be an empty JSON object.";

    private Task<HttpResponseMessage> Cancel(string id, string body = "{}") =>
        _client.Post($"/api/orders/{id}/cancellation", body);

    /// <summary>Posts with exactly this Content-Type header, or none.</summary>
    private Task<HttpResponseMessage> PostAs(string url, string body, string? contentType)
    {
        var content = new StringContent(body);
        content.Headers.Remove("Content-Type");
        if (contentType is not null) Assert.True(content.Headers.TryAddWithoutValidation("Content-Type", contentType));
        return _client.PostAsync(url, content);
    }

    private static async Task AssertError(HttpResponseMessage resp, HttpStatusCode status, string code, string? message = null)
    {
        Assert.Equal(status, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var error = doc.RootElement.GetProperty("error");
        Assert.Equal(code, error.GetProperty("code").GetString());
        if (message is not null) Assert.Equal(message, error.GetProperty("message").GetString());
    }

    /// <summary>Runs every step of a scenario in spec/order-scenarios.json, comparing status and exact body.</summary>
    [Theory]
    [InlineData("OS-13")]
    [InlineData("OS-19")]
    [InlineData("OS-20")]
    [InlineData("OS-28")]
    [InlineData("OS-29")]
    [InlineData("OS-31")]
    [InlineData("OS-32")]
    [InlineData("OS-33")]
    [InlineData("OS-34")]
    [InlineData("OS-35")]
    [InlineData("OS-36")]
    [InlineData("OS-37")]
    [InlineData("OS-38")]
    [InlineData("OS-39")]
    public async Task ScenarioEndToEnd(string scenarioId)
    {
        var repo = Path.GetDirectoryName(Path.GetDirectoryName(Fixtures.DataPath))!;
        using var doc = JsonDocument.Parse(File.ReadAllText(Path.Combine(repo, "spec", "order-scenarios.json")));
        var scenario = doc.RootElement.GetProperty("scenarios").EnumerateArray()
            .Single(s => s.GetProperty("id").GetString() == scenarioId);
        var number = 0;
        foreach (var step in scenario.GetProperty("steps").EnumerateArray())
        {
            number++;
            var orderId = step.TryGetProperty("orderId", out var idElement) ? idElement.GetInt64().ToString() : "";
            var request = step.TryGetProperty("request", out var requestElement) ? requestElement.GetRawText() : "";
            var resp = step.GetProperty("action").GetString() switch
            {
                "save" => await _client.Post("/api/orders", request),
                "amend" => await _client.Post($"/api/orders/{orderId}/amendments", request),
                "read" => await Read(orderId),
                "cancel" => await Cancel(orderId),
                "dispatch" => await Dispatch(orderId, step.TryGetProperty("asOfDate", out var asOf) ? $$"""{"asOfDate":"{{asOf.GetString()}}"}""" : "{}"),
                "preview" => await _client.Post($"/api/orders/{orderId}/amendment-checks", request),
                "check" => await _client.Post("/api/credit-checks", request),
                "list" => await _client.GetAsync($"/api/customers/{step.GetProperty("customerId").GetString()}/orders"),
                var action => throw new InvalidOperationException($"unknown action {action}"),
            };
            var expect = step.GetProperty("expect");
            var where = $"{scenarioId}.{number}";
            Assert.True(expect.GetProperty("status").GetInt32() == (int)resp.StatusCode, $"{where}: status {resp.StatusCode}");
            var text = await resp.Content.ReadAsStringAsync();
            if (expect.TryGetProperty("body", out var body))
                Assert.Equal(JsonSerializer.Serialize(body), text);
            else
                Assert.Equal(expect.GetProperty("errorCode").GetString(), OrderHttp.ErrorCode(text));
        }
    }

    [Fact]
    public async Task CreditCheckCountsOpenOrdersWithLinesAndOriginalLines()
    {
        await Save(Lines("P001", 40));
        const string held = "Held: not enough stock of P001 (21 ordered, 20 available, 40 on open orders).";
        foreach (var body in new[]
        {
            $$"""{"customerId":"C002","lines":{{Lines("P001", 21)}},"asOfDate":"2026-12-01"}""",
            $$"""{"customerId":"C002","lines":{{Lines("P001", 21)}},"originalLines":{{Lines("P001", 20)}},"asOfDate":"2026-12-01"}""",
        })
        {
            var resp = await _client.Post("/api/credit-checks", body);
            Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
            Assert.Equal(258000, doc.RootElement.GetProperty("availableCreditCents").GetInt64());
            Assert.StartsWith(held, doc.RootElement.GetProperty("reasonText").GetString());
        }
    }

    [Fact]
    public async Task AmendmentLeavesItsOwnOrderOutOs17()
    {
        await Save(Lines("P001", 55));
        var resp = await Amend("1", Lines("P001", 58));
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.True(doc.RootElement.GetProperty("saved").GetBoolean());
        Assert.Equal("Approved: order is within available credit of $3,000.00. The amendment adds $27.00.",
            doc.RootElement.GetProperty("result").GetProperty("reasonText").GetString());
        await AssertOrder(1, 52200, """[{"productId":"P001","quantity":58}]""");
    }

    [Fact]
    public async Task SecondSaveIsHeldForCreditOs14()
    {
        await Save(Lines("P003", 100));
        var resp = await Save(Lines("P003", 60));
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.False(doc.RootElement.GetProperty("saved").GetBoolean());
        Assert.Equal("Held: order exceeds available credit of $1,001.00 ($1,999.00 on open orders) by $198.40.",
            doc.RootElement.GetProperty("result").GetProperty("reasonText").GetString());
        Assert.Equal(HttpStatusCode.NotFound, (await Read("2")).StatusCode);
    }

    [Fact]
    public async Task CancelAnswersTheReadBody()
    {
        await Save(Lines("P001", 20));
        var resp = await Cancel("1");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.StartsWith("""{"orderId":1,"customerId":"C002","orderTotalCents":""", await resp.Content.ReadAsStringAsync());
        await AssertError(await Cancel("1"), HttpStatusCode.Conflict, "ORDER_CANCELLED", Cancelled);
        await AssertError(await Amend("1", Lines("P001", 15)), HttpStatusCode.Conflict, "ORDER_CANCELLED", Cancelled);
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""", cancelled: true);
    }

    [Theory]
    [InlineData("""{"x":1}""")]
    [InlineData("[]")]
    [InlineData("")]
    [InlineData("null")]
    [InlineData("not json")]
    public async Task CancelBodyMustBeAnEmptyObject(string body)
    {
        await Save(Lines("P001", 20));
        await AssertError(await Cancel("1", body), HttpStatusCode.BadRequest, "INVALID_REQUEST", InvalidCancel);
        // The shape comes before the order number.
        await AssertError(await Cancel("9", body), HttpStatusCode.BadRequest, "INVALID_REQUEST", InvalidCancel);
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""");
    }

    [Theory]
    [InlineData("abc")]
    [InlineData("0")]
    [InlineData("9")]
    public async Task CancelOfBadOrMissingNumberIs404(string id)
    {
        await Save(Lines("P001", 20));
        await AssertError(await Cancel(id), HttpStatusCode.NotFound, "ORDER_NOT_FOUND");
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""");
    }

    // ---- release 11: dispatch

    private const string Dispatched = "That order is dispatched.";

    private Task<HttpResponseMessage> Dispatch(string id, string body = "{}") =>
        _client.Post($"/api/orders/{id}/dispatch", body);

    private Task<HttpResponseMessage> DispatchOn(string id, string date) =>
        Dispatch(id, $$"""{"asOfDate":"{{date}}"}""");

    private async Task<long> CustomerOwed(string customerId)
    {
        var resp = await _client.GetAsync("/api/customers");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.EnumerateArray().Single(c => c.GetProperty("id").GetString() == customerId)
            .GetProperty("balanceOwedCents").GetInt64();
    }

    [Fact]
    public async Task DispatchAnswersTheReadBody()
    {
        await Save(Lines("P001", 20));
        var resp = await DispatchOn("1", "2026-12-01");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.Equal(
            """{"orderId":1,"customerId":"C002","orderTotalCents":21000,"cancelled":false,"dispatchDate":"2026-12-01","lines":[{"productId":"P001","quantity":20}]}""",
            await resp.Content.ReadAsStringAsync());
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""", dispatchDate: "2026-12-01");
    }

    [Fact]
    public async Task DispatchWithoutADateUsesTheSameDefaultAsASave()
    {
        // Saved long ago, so any default date is on or after the order date.
        await _client.Post("/api/orders", $$"""{"customerId":"C002","lines":{{Lines("P001", 20)}},"asOfDate":"2020-01-01"}""");
        var resp = await Dispatch("1");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.Contains($"\"dispatchDate\":\"{AsOfDate.TodayUtc():yyyy-MM-dd}\"", await resp.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task DispatchValidationOrder()
    {
        // 415 comes first, whatever the body or the order number.
        await AssertError(await PostAs("/api/orders/7/dispatch", "{}", "text/plain"), HttpStatusCode.UnsupportedMediaType,
            "UNSUPPORTED_MEDIA_TYPE", UnsupportedMediaType);
        await AssertError(await PostAs("/api/orders/7/dispatch", "not json", null), HttpStatusCode.UnsupportedMediaType,
            "UNSUPPORTED_MEDIA_TYPE");
        // Then the shape, before the date and the order number.
        foreach (var body in new[] { "[]", """{"x":1}""", """{"asOfDate":5}""", """{"asOfDate":"2026-12-01","x":1}""", "", "null", "not json" })
            await AssertError(await Dispatch("7", body), HttpStatusCode.BadRequest, "INVALID_REQUEST",
                "Body must be a JSON object with an optional string asOfDate.");
        // Then the date, before the order number.
        await AssertError(await DispatchOn("7", "2026-02-30"), HttpStatusCode.BadRequest, "INVALID_AS_OF_DATE");
        // Then the order.
        await AssertError(await Dispatch("7"), HttpStatusCode.NotFound, "ORDER_NOT_FOUND", "No saved order with that number.");
        await AssertError(await Dispatch("abc"), HttpStatusCode.NotFound, "ORDER_NOT_FOUND");

        // Then the state, the date order and the stock, in that order.
        await Save(Lines("P001", 20));                                                           // order 1
        await _client.Post("/api/orders", $$"""{"customerId":"C002","lines":{{Lines("P001", 61)}},"asOfDate":"2026-12-01","allowPartial":true}"""); // order 2
        await Save(Lines("P003", 5));                                                            // order 3
        Assert.Equal(HttpStatusCode.OK, (await Cancel("3")).StatusCode);

        await AssertError(await DispatchOn("3", "2026-12-01"), HttpStatusCode.Conflict, "ORDER_CANCELLED", Cancelled);
        await AssertError(await DispatchOn("2", "2026-11-30"), HttpStatusCode.Conflict, "DISPATCH_BEFORE_ORDER_DATE",
            "The dispatch date is before the order date.");
        await AssertError(await DispatchOn("2", "2026-12-01"), HttpStatusCode.Conflict, "NOT_ENOUGH_STOCK",
            "Not enough stock to dispatch order 2: P001 (61 ordered, 60 on hand).");
        await AssertOrder(2, 54900, """[{"productId":"P001","quantity":61}]""");

        Assert.Equal(HttpStatusCode.OK, (await DispatchOn("1", "2026-12-01")).StatusCode);
        await AssertError(await DispatchOn("1", "2026-12-01"), HttpStatusCode.Conflict, "ORDER_DISPATCHED", Dispatched);
    }

    [Fact]
    public async Task DispatchedOrderCannotBeAmendedPreviewedCancelledOrDispatched()
    {
        await Save(Lines("P001", 20));
        Assert.Equal(HttpStatusCode.OK, (await DispatchOn("1", "2026-12-01")).StatusCode);
        await AssertError(await Amend("1", Lines("P001", 25)), HttpStatusCode.Conflict, "ORDER_DISPATCHED", Dispatched);
        await AssertError(await Preview("1", Lines("P001", 25)), HttpStatusCode.Conflict, "ORDER_DISPATCHED", Dispatched);
        await AssertError(await Cancel("1"), HttpStatusCode.Conflict, "ORDER_DISPATCHED", Dispatched);
        await AssertError(await Dispatch("1"), HttpStatusCode.Conflict, "ORDER_DISPATCHED", Dispatched);
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""", dispatchDate: "2026-12-01");
    }

    [Fact]
    public async Task CancelledOrderStillAnswersCancelledToADispatchedCheck()
    {
        // ORDER_CANCELLED is answered for a cancelled order by every route; a dispatched one never is cancelled.
        await Save(Lines("P001", 20));
        await Cancel("1");
        await AssertError(await Amend("1", Lines("P001", 15)), HttpStatusCode.Conflict, "ORDER_CANCELLED", Cancelled);
        await AssertError(await Dispatch("1"), HttpStatusCode.Conflict, "ORDER_CANCELLED", Cancelled);
    }

    [Fact]
    public async Task ListShowsTheDispatchDate()
    {
        await Save(Lines("P001", 20));
        await DispatchOn("1", "2026-12-02");
        var resp = await _client.GetAsync("/api/customers/C002/orders");
        Assert.Equal(
            """[{"orderId":1,"orderDate":"2026-12-01","cancelled":false,"dispatchDate":"2026-12-02","orderTotalCents":21000,"lines":[{"productId":"P001","quantity":20}]}]""",
            await resp.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task TwoDispatchesCannotOvershipStock()
    {
        // 40 and 30 of P001 are each within the 60 in the catalogue but not together. Each request has its own
        // connection, so only reading the dispatched quantities inside the write transaction refuses the second.
        Assert.Equal(HttpStatusCode.Created, (await Save(Lines("P001", 40))).StatusCode);
        Assert.Equal(HttpStatusCode.Created, (await AmendPartialSave(Lines("P001", 30))).StatusCode);
        var first = _factory.CreateClient();
        var second = _factory.CreateClient();
        using var start = new Barrier(2);
        var responses = await Task.WhenAll(
            Task.Run(() => { start.SignalAndWait(); return first.Post("/api/orders/1/dispatch", """{"asOfDate":"2026-12-01"}"""); }),
            Task.Run(() => { start.SignalAndWait(); return second.Post("/api/orders/2/dispatch", """{"asOfDate":"2026-12-01"}"""); }));

        Assert.Single(responses, r => r.StatusCode == HttpStatusCode.OK);
        var refused = Assert.Single(responses, r => r.StatusCode == HttpStatusCode.Conflict);
        var body = await refused.Content.ReadAsStringAsync();
        Assert.Equal("NOT_ENOUGH_STOCK", OrderHttp.ErrorCode(body));
        // Whichever went second is told what the first left: 30 of the 60 are gone, or 40.
        Assert.True(body.Contains("order 2: P001 (30 ordered, 20 on hand)") || body.Contains("order 1: P001 (40 ordered, 30 on hand)"), body);
    }

    private Task<HttpResponseMessage> AmendPartialSave(string lines) =>
        _client.Post("/api/orders", $$"""{"customerId":"C002","lines":{{lines}},"asOfDate":"2026-12-01","allowPartial":true}""");

    [Fact]
    public async Task CustomersOwedIncludesDispatchedOrders()
    {
        Assert.Equal(0, await CustomerOwed("C002"));
        await Save(Lines("P001", 20));
        Assert.Equal(0, await CustomerOwed("C002"));          // open orders are not owed
        await DispatchOn("1", "2026-12-01");
        Assert.Equal(21000, await CustomerOwed("C002"));
        Assert.Equal(HttpStatusCode.NoContent, (await _client.Post("/api/test/reset")).StatusCode);
        Assert.Equal(0, await CustomerOwed("C002"));
    }

    [Fact]
    public async Task CustomersAnswersTheSameFieldsAndOnlyOwedMoves()
    {
        var before = await (await _client.GetAsync("/api/customers")).Content.ReadAsStringAsync();
        await Save(Lines("P001", 20));
        await DispatchOn("1", "2026-12-01");
        var after = await (await _client.GetAsync("/api/customers")).Content.ReadAsStringAsync();
        using var a = JsonDocument.Parse(before);
        using var b = JsonDocument.Parse(after);
        Assert.Equal(a.RootElement.GetArrayLength(), b.RootElement.GetArrayLength());
        for (var i = 0; i < a.RootElement.GetArrayLength(); i++)
        {
            var x = a.RootElement[i];
            var y = b.RootElement[i];
            Assert.Equal(["id", "name", "creditLimitCents", "balanceOwedCents", "pendingPaymentsCents"],
                y.EnumerateObject().Select(p => p.Name));
            foreach (var name in new[] { "id", "name", "creditLimitCents", "pendingPaymentsCents" })
                Assert.Equal(x.GetProperty(name).GetRawText(), y.GetProperty(name).GetRawText());
            if (y.GetProperty("id").GetString() != "C002")
                Assert.Equal(x.GetProperty("balanceOwedCents").GetInt64(), y.GetProperty("balanceOwedCents").GetInt64());
        }
    }

    [Fact]
    public async Task CustomersTakesNoWriteLock()
    {
        await Save(Lines("P001", 20));
        using var blocker = new Microsoft.Data.Sqlite.SqliteConnection($"Data Source={_factory.DbPath};Pooling=False");
        blocker.Open();
        try
        {
            using (var begin = blocker.CreateCommand())
            {
                begin.CommandText = "BEGIN IMMEDIATE";
                begin.ExecuteNonQuery();
            }
            var watch = System.Diagnostics.Stopwatch.StartNew();
            var resp = await _client.GetAsync("/api/customers");
            watch.Stop();
            Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
            Assert.True(watch.Elapsed < TimeSpan.FromSeconds(2), $"customers took {watch.Elapsed}");
        }
        finally
        {
            using var rollback = blocker.CreateCommand();
            rollback.CommandText = "ROLLBACK";
            rollback.ExecuteNonQuery();
        }
    }

    [Fact]
    public async Task CreditCheckCountsADispatchedOrderOnceAsAnInvoiceOs31()
    {
        await Save(Lines("P001", 20));
        await DispatchOn("1", "2026-12-01");
        var resp = await _client.Post("/api/credit-checks", """{"customerId":"C002","orderTotal":"2800.00","asOfDate":"2026-12-01"}""");
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.Equal(21000, doc.RootElement.GetProperty("balanceOwedCents").GetInt64());
        Assert.Equal(279000, doc.RootElement.GetProperty("availableCreditCents").GetInt64());
        Assert.Equal("Held: order exceeds available credit of $2,790.00 by $10.00.",
            doc.RootElement.GetProperty("reasonText").GetString());
    }

    [Fact]
    public async Task ConcurrentSavesThroughTheEndpointApproveOnlyOne()
    {
        // Review Focus 2 through the real endpoint: eight saves of C002 P003 x 100 ($1,999.00) at once. Each request
        // opens its own connection, so only reading open orders inside the write transaction keeps all but one held.
        var responses = await Task.WhenAll(Enumerable.Range(0, 8).Select(_ => Task.Run(() => Save(Lines("P003", 100)))));
        var bodies = await Task.WhenAll(responses.Select(r => r.Content.ReadAsStringAsync()));

        Assert.Single(responses, r => r.StatusCode == HttpStatusCode.Created);
        Assert.Equal(7, responses.Count(r => r.StatusCode == HttpStatusCode.OK));
        Assert.Single(bodies, b => b.StartsWith("""{"orderId":1,"saved":true,"""));
        foreach (var held in bodies.Where(b => !b.StartsWith("""{"orderId":1,""")))
        {
            using var doc = JsonDocument.Parse(held);
            Assert.False(doc.RootElement.GetProperty("saved").GetBoolean());
            Assert.Equal("Held: order exceeds available credit of $1,001.00 ($1,999.00 on open orders) by $998.00.",
                doc.RootElement.GetProperty("result").GetProperty("reasonText").GetString());
        }
        Assert.Equal(HttpStatusCode.NotFound, (await Read("2")).StatusCode);
    }

    public static TheoryData<string, string?> RejectedContentTypes()
    {
        var data = new TheoryData<string, string?>();
        foreach (var route in new[] { "save", "amend", "preview", "cancel" })
            foreach (var type in new[] { null, "text/plain", "application/x-www-form-urlencoded", "multipart/form-data", "application/jsonx",
                         "application/json, text/plain" })
                data.Add(route, type);
        return data;
    }

    /// <summary>The media type is the text before the first ';', trimmed, in any case; parameters are not read.</summary>
    public static TheoryData<string, string, HttpStatusCode> AcceptedContentTypes()
    {
        var data = new TheoryData<string, string, HttpStatusCode>();
        foreach (var (route, status) in new[] { ("save", HttpStatusCode.Created), ("amend", HttpStatusCode.OK), ("preview", HttpStatusCode.OK), ("cancel", HttpStatusCode.OK) })
            foreach (var type in new[] { "application/json", "Application/JSON", "application/json; charset=utf-8", "application/json;",
                         "application/json ; charset=utf-8", "application/json; =x" })
                data.Add(route, type, status);
        return data;
    }

    private static (string Url, string Body) Route(string route, string id = "1") => route switch
    {
        "save" => ("/api/orders", $$"""{"customerId":"C002","lines":{{Lines("P001", 10)}},"asOfDate":"2026-12-01"}"""),
        "amend" => ($"/api/orders/{id}/amendments", $$"""{"lines":{{Lines("P001", 10)}},"asOfDate":"2026-12-01"}"""),
        "preview" => ($"/api/orders/{id}/amendment-checks", $$"""{"lines":{{Lines("P001", 10)}},"asOfDate":"2026-12-01"}"""),
        _ => ($"/api/orders/{id}/cancellation", "{}"),
    };

    [Theory]
    [MemberData(nameof(RejectedContentTypes))]
    public async Task OtherContentTypesAre415AndChangeNothing(string route, string? contentType)
    {
        await Save(Lines("P001", 20));
        var (url, body) = Route(route);
        await AssertError(await PostAs(url, body, contentType), HttpStatusCode.UnsupportedMediaType,
            "UNSUPPORTED_MEDIA_TYPE", UnsupportedMediaType);
        await AssertOrder(1, 21000, """[{"productId":"P001","quantity":20}]""");
        Assert.Equal(HttpStatusCode.NotFound, (await Read("2")).StatusCode);
    }

    [Theory]
    [InlineData("amend", "abc")]
    [InlineData("amend", "9")]
    [InlineData("preview", "abc")]
    [InlineData("preview", "9")]
    [InlineData("cancel", "abc")]
    [InlineData("cancel", "9")]
    public async Task UnsupportedMediaTypeComesBeforeTheOrderNumber(string route, string id)
    {
        var (url, body) = Route(route, id);
        await AssertError(await PostAs(url, body, "text/plain"), HttpStatusCode.UnsupportedMediaType, "UNSUPPORTED_MEDIA_TYPE");
        await AssertError(await PostAs(url, "not json", null), HttpStatusCode.UnsupportedMediaType, "UNSUPPORTED_MEDIA_TYPE");
    }

    [Theory]
    [MemberData(nameof(AcceptedContentTypes))]
    public async Task JsonContentTypesAreAccepted(string route, string contentType, HttpStatusCode status)
    {
        await Save(Lines("P001", 20));
        var (url, body) = Route(route);
        var resp = await PostAs(url, body, contentType);
        Assert.Equal(status, resp.StatusCode);
        var read = await Read(route == "save" ? "2" : "1");
        Assert.Equal(HttpStatusCode.OK, read.StatusCode);
        var stored = await read.Content.ReadAsStringAsync();
        Assert.Contains(route == "cancel" ? "\"cancelled\":true" : route == "preview" ? "\"quantity\":20" : "\"quantity\":10", stored);
    }
}

public sealed class OrderApiWithoutResetTests : IDisposable
{
    private readonly OrderFactory _factory = new(allowReset: false);

    public void Dispose() => _factory.Dispose();

    [Fact]
    public async Task ResetIs404AndDeletesNothing()
    {
        var client = _factory.CreateClient();
        var save = await client.Post("/api/orders",
            """{"customerId":"C002","lines":[{"productId":"P001","quantity":"20"}],"asOfDate":"2026-12-01"}""");
        Assert.Equal(HttpStatusCode.Created, save.StatusCode);
        var reset = await client.Post("/api/test/reset");
        Assert.Equal(HttpStatusCode.NotFound, reset.StatusCode);
        Assert.Equal("", await reset.Content.ReadAsStringAsync());
        Assert.Equal(HttpStatusCode.OK, (await client.GetAsync("/api/orders/1")).StatusCode);
    }
}
