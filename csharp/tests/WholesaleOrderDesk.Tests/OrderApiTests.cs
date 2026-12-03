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

    public OrderApiTests(OrderFactory factory)
    {
        _client = factory.CreateClient();
        Assert.Equal(HttpStatusCode.NoContent, _client.Post("/api/test/reset").Result.StatusCode);
    }

    private static string Lines(string product, int qty) => $$"""[{"productId":"{{product}}","quantity":"{{qty}}"}]""";

    private Task<HttpResponseMessage> Save(string lines) =>
        _client.Post("/api/orders", $$"""{"customerId":"C002","lines":{{lines}},"asOfDate":"2026-12-01"}""");

    private Task<HttpResponseMessage> Amend(string id, string lines) =>
        _client.Post($"/api/orders/{id}/amendments", $$"""{"lines":{{lines}},"asOfDate":"2026-12-01"}""");

    private Task<HttpResponseMessage> Read(string id) => _client.GetAsync($"/api/orders/{id}");

    private async Task AssertOrder(long id, long total, string expectedLines)
    {
        var resp = await Read(id.ToString());
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.Equal($$"""{"orderId":{{id}},"customerId":"C002","orderTotalCents":{{total}},"lines":{{expectedLines}}}""",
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
