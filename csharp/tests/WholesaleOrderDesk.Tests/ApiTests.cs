using System.Net;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Mvc.Testing;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class ApiTests : IClassFixture<ApiTests.Factory>
{
    public sealed class Factory : WebApplicationFactory<Program>
    {
        protected override void ConfigureWebHost(Microsoft.AspNetCore.Hosting.IWebHostBuilder builder)
        {
            var data = CustomerStore.FindDefaultDataPath(AppContext.BaseDirectory)
                ?? throw new InvalidOperationException("data/customers.json not found");
            builder.UseSetting("data", data);
        }
    }

    private readonly HttpClient _client;

    public ApiTests(Factory factory) => _client = factory.CreateClient();

    private Task<HttpResponseMessage> Post(string body) =>
        _client.PostAsync("/api/credit-checks", new StringContent(body, Encoding.UTF8, "application/json"));

    [Fact]
    public async Task OneCentOverIsHeld()
    {
        var resp = await Post("""{"customerId":"C001","orderTotal":"2500.01","asOfDate":"2026-12-01"}""");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var root = doc.RootElement;
        Assert.Equal("hold", root.GetProperty("decision").GetString());
        Assert.Equal(1, root.GetProperty("shortfallCents").GetInt64());
        Assert.Equal("EXCEEDS_AVAILABLE_CREDIT", root.GetProperty("reasonCode").GetString());
    }

    private static string ErrorCode(string json)
    {
        using var doc = JsonDocument.Parse(json);
        return doc.RootElement.GetProperty("error").GetProperty("code").GetString()!;
    }

    [Fact]
    public async Task OverdueAndOverLimitGivesSixteenFieldsAndBothReasons()
    {
        var resp = await Post("""{"customerId":"C001","orderTotal":"2500.01","asOfDate":"2026-12-21"}""");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var root = doc.RootElement;
        Assert.Equal(16, root.EnumerateObject().Count());
        Assert.Equal(new[] { "OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT" },
            root.GetProperty("holdReasons").EnumerateArray().Select(e => e.GetString()).ToArray());
    }

    [Fact]
    public async Task ApproveWritesExplicitNullOldestOverdueInvoice()
    {
        var resp = await Post("""{"customerId":"C001","orderTotal":"10.00","asOfDate":"2026-12-20"}""");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var root = doc.RootElement;
        Assert.Equal(16, root.EnumerateObject().Count());
        Assert.Equal(JsonValueKind.Null, root.GetProperty("oldestOverdueInvoiceId").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("oldestOverdueDays").ValueKind);
        Assert.Equal(0, root.GetProperty("holdReasons").GetArrayLength());
    }

    [Fact]
    public async Task ImpossibleAsOfDateIsInvalidAsOfDate()
    {
        var resp = await Post("""{"customerId":"C001","orderTotal":"10.00","asOfDate":"2027-02-29"}""");
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        Assert.Equal("INVALID_AS_OF_DATE", ErrorCode(await resp.Content.ReadAsStringAsync()));
    }

    [Theory]
    [InlineData("null")]
    [InlineData("20261201")]
    [InlineData("true")]
    [InlineData("[]")]
    [InlineData("{}")]
    public async Task NonStringAsOfDateIsInvalidRequest(string value)
    {
        var resp = await Post("{\"customerId\":\"C001\",\"orderTotal\":\"10.00\",\"asOfDate\":" + value + "}");
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        Assert.Equal("INVALID_REQUEST", ErrorCode(await resp.Content.ReadAsStringAsync()));
    }

    [Fact]
    public async Task BadOrderTotalBeatsBadAsOfDate()
    {
        var resp = await Post("""{"customerId":"C001","orderTotal":"abc","asOfDate":"2027-02-29"}""");
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        Assert.Equal("INVALID_ORDER_TOTAL", ErrorCode(await resp.Content.ReadAsStringAsync()));
    }

    [Fact]
    public async Task EmptyAsOfDateIsInvalidAsOfDate()
    {
        var resp = await Post("""{"customerId":"C001","orderTotal":"10.00","asOfDate":""}""");
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        Assert.Equal("INVALID_AS_OF_DATE", ErrorCode(await resp.Content.ReadAsStringAsync()));
    }

    [Fact]
    public async Task OmittedAsOfDateUsesDefaultAndApproves()
    {
        var resp = await Post("""{"customerId":"C002","orderTotal":"100.00"}""");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.Equal("approve", doc.RootElement.GetProperty("decision").GetString());
    }

    [Fact]
    public async Task BadAsOfDateBeatsUnknownCustomer()
    {
        var resp = await Post("""{"customerId":"C999","orderTotal":"10.00","asOfDate":"2027-02-29"}""");
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        Assert.Equal("INVALID_AS_OF_DATE", ErrorCode(await resp.Content.ReadAsStringAsync()));
    }

    [Fact]
    public async Task UnknownCustomerIs404()
    {
        var resp = await Post("""{"customerId":"C999","orderTotal":"10.00"}""");
        Assert.Equal(HttpStatusCode.NotFound, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.Equal("CUSTOMER_NOT_FOUND", doc.RootElement.GetProperty("error").GetProperty("code").GetString());
    }

    [Fact]
    public async Task InvalidTotalIs400()
    {
        var resp = await Post("""{"customerId":"C001","orderTotal":"abc"}""");
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.Equal("INVALID_ORDER_TOTAL", doc.RootElement.GetProperty("error").GetProperty("code").GetString());
    }

    [Theory]
    [InlineData("not json")]
    [InlineData("{}")]
    [InlineData("""{"customerId":"C001"}""")]
    [InlineData("""{"customerId":"C001","orderTotal":2500.01}""")]
    [InlineData("[]")]
    [InlineData("""{"customerId":"\ud800","orderTotal":"10.00"}""")]
    [InlineData("""{"customerId":"C001","orderTotal":"\ud800"}""")]
    [InlineData("""{"customerId":"C001","orderTotal":"10.00","asOfDate":"\ud800"}""")]
    public async Task MalformedBodyIsInvalidRequest(string body)
    {
        var resp = await Post(body);
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.Equal("INVALID_REQUEST", doc.RootElement.GetProperty("error").GetProperty("code").GetString());
    }

    [Fact]
    public async Task NonJsonContentTypeIsStillInvalidRequestNotFramework415()
    {
        var resp = await _client.PostAsync("/api/credit-checks", new StringContent("hello", Encoding.UTF8, "text/plain"));
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.Equal("INVALID_REQUEST", doc.RootElement.GetProperty("error").GetProperty("code").GetString());
    }

    [Fact]
    public async Task CustomersListsSevenInFileOrder()
    {
        var resp = await _client.GetAsync("/api/customers");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.Equal(7, doc.RootElement.GetArrayLength());
        Assert.Equal(
            """{"id":"C001","name":"Harbour Foods","creditLimitCents":500000,"balanceOwedCents":250000,"pendingPaymentsCents":70000}""",
            doc.RootElement[0].GetRawText());
    }

    [Fact]
    public async Task CorsPreflightAllowsPort5102()
    {
        var req = new HttpRequestMessage(HttpMethod.Options, "/api/credit-checks");
        req.Headers.Add("Origin", "http://localhost:5102");
        req.Headers.Add("Access-Control-Request-Method", "POST");
        req.Headers.Add("Access-Control-Request-Headers", "content-type");
        var resp = await _client.SendAsync(req);
        Assert.Equal("http://localhost:5102", resp.Headers.GetValues("Access-Control-Allow-Origin").Single());
    }
}
