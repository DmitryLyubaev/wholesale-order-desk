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
        private readonly string? _products;
        private readonly string _db = Path.Combine(Path.GetTempPath(), $"wod-apitests-{Guid.NewGuid():N}.db");

        public Factory() { }

        internal Factory(string products) => _products = products;

        protected override void ConfigureWebHost(Microsoft.AspNetCore.Hosting.IWebHostBuilder builder)
        {
            var data = CustomerStore.FindDefaultDataPath(AppContext.BaseDirectory)
                ?? throw new InvalidOperationException("data/customers.json not found");
            builder.UseSetting("data", data);
            builder.UseSetting("db", _db);
            if (_products is not null) builder.UseSetting("products", _products);
        }

        protected override void Dispose(bool disposing)
        {
            base.Dispose(disposing);
            if (File.Exists(_db)) File.Delete(_db);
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
    public async Task OverdueAndOverLimitGivesTwentyFieldsAndBothReasons()
    {
        var resp = await Post("""{"customerId":"C001","orderTotal":"2500.01","asOfDate":"2026-12-21"}""");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var root = doc.RootElement;
        Assert.Equal(20, root.EnumerateObject().Count());
        Assert.Equal(["shipTotalCents", "backOrderTotalCents", "originalTotalCents", "amendmentDeltaCents"],
            root.EnumerateObject().Skip(16).Select(p => p.Name).ToArray());
        Assert.Equal(JsonValueKind.Null, root.GetProperty("shipTotalCents").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("backOrderTotalCents").ValueKind);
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
        Assert.Equal(20, root.EnumerateObject().Count());
        Assert.Equal(["shipTotalCents", "backOrderTotalCents", "originalTotalCents", "amendmentDeltaCents"],
            root.EnumerateObject().Skip(16).Select(p => p.Name).ToArray());
        Assert.Equal(JsonValueKind.Null, root.GetProperty("shipTotalCents").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("backOrderTotalCents").ValueKind);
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

    private static string TwoP001Lines =>
        """{"customerId":"C002","lines":[{"productId":"P001","quantity":"6"},{"productId":"P001","quantity":"6"}],"asOfDate":"2026-12-01"}""";

    [Fact]
    public async Task LinesOrderGivesTwentyFieldsAndNineFieldLines()
    {
        var resp = await Post(TwoP001Lines);
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var root = doc.RootElement;
        Assert.Equal(20, root.EnumerateObject().Count());
        Assert.Equal(["shipTotalCents", "backOrderTotalCents", "originalTotalCents", "amendmentDeltaCents"],
            root.EnumerateObject().Skip(16).Select(p => p.Name).ToArray());
        Assert.Equal(JsonValueKind.Null, root.GetProperty("shipTotalCents").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("backOrderTotalCents").ValueKind);
        Assert.Equal(12600, root.GetProperty("orderTotalCents").GetInt64());
        var lines = root.GetProperty("lines");
        Assert.Equal(2, lines.GetArrayLength());
        foreach (var line in lines.EnumerateArray())
        {
            Assert.Equal(9, line.EnumerateObject().Count());
            Assert.Equal(6, line.GetProperty("quantity").GetInt32());
            Assert.Equal(12, line.GetProperty("pricedQuantity").GetInt32());
            Assert.Equal(1050, line.GetProperty("unitPriceCents").GetInt64());
            Assert.Equal(10, line.GetProperty("breakMinQuantity").GetInt32());
            Assert.Equal(6300, line.GetProperty("lineTotalCents").GetInt64());
            Assert.Equal(6, line.GetProperty("allocatedQuantity").GetInt32());
            Assert.Equal(0, line.GetProperty("shortQuantity").GetInt32());
        }
    }

    [Fact]
    public async Task TypedTotalWritesExplicitNullLines()
    {
        var resp = await Post("""{"customerId":"C001","orderTotal":"10.00","asOfDate":"2026-12-01"}""");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.Contains("\"lines\":null", await resp.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task ProductsListsSixInFileOrder()
    {
        var resp = await _client.GetAsync("/api/products");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.Equal(6, doc.RootElement.GetArrayLength());
        Assert.Equal(
            """{"id":"P001","name":"Crushed tomatoes, carton of 12","availableQuantity":60,"breaks":[{"minQuantity":1,"unitPriceCents":1200},{"minQuantity":10,"unitPriceCents":1050},{"minQuantity":50,"unitPriceCents":900}]}""",
            doc.RootElement[0].GetRawText());
    }

    [Fact]
    public async Task LineKeysComeInTheNineFieldOrder()
    {
        var resp = await Post(TwoP001Lines);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var keys = doc.RootElement.GetProperty("lines")[0].EnumerateObject().Select(p => p.Name).ToArray();
        Assert.Equal(new[]
        {
            "productId", "productName", "quantity", "pricedQuantity", "unitPriceCents",
            "breakMinQuantity", "lineTotalCents", "allocatedQuantity", "shortQuantity",
        }, keys);
    }

    [Fact]
    public async Task ProductP006HasNoStock()
    {
        var resp = await _client.GetAsync("/api/products");
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var p006 = doc.RootElement.EnumerateArray().Single(p => p.GetProperty("id").GetString() == "P006");
        Assert.Equal(0, p006.GetProperty("availableQuantity").GetInt32());
    }

    [Fact]
    public async Task Cc69SecondLineIsPartlyAllocatedInRawJson()
    {
        var resp = await Post("""{"customerId":"C002","lines":[{"productId":"P001","quantity":"40"},{"productId":"P001","quantity":"21"}],"asOfDate":"2026-12-01"}""");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        Assert.Contains("\"allocatedQuantity\":20,\"shortQuantity\":1",
            doc.RootElement.GetProperty("lines")[1].GetRawText());
    }

    private const string Cc79Lines =
        "\"lines\":[{\"productId\":\"P006\",\"quantity\":\"2\"},{\"productId\":\"P001\",\"quantity\":\"60\"}]";

    private const string InvalidRequestMessage =
        "Body must be a JSON object with a string customerId, exactly one of a string orderTotal or a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate, an optional boolean allowPartial (with lines only), and an optional originalLines array of the same shape as lines (with lines only).";

    [Fact]
    public async Task AllowPartialTrueShipsWhatIsInStock()
    {
        var resp = await Post("{\"customerId\":\"C002\"," + Cc79Lines + ",\"allowPartial\":true,\"asOfDate\":\"2026-12-01\"}");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        var text = await resp.Content.ReadAsStringAsync();
        Assert.EndsWith("\"shipTotalCents\":54000,\"backOrderTotalCents\":360000,\"originalTotalCents\":null,\"amendmentDeltaCents\":null}", text);
        Assert.Contains("Approved: ships $540.00 now, within available credit of $3,000.00. $3,600.00 on back order.", text);
    }

    [Fact]
    public async Task AllowPartialFalseGivesNullsAndTheWholeOrderText()
    {
        var resp = await Post("{\"customerId\":\"C002\"," + Cc79Lines + ",\"allowPartial\":false,\"asOfDate\":\"2026-12-01\"}");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        var text = await resp.Content.ReadAsStringAsync();
        Assert.EndsWith("\"shipTotalCents\":null,\"backOrderTotalCents\":null,\"originalTotalCents\":null,\"amendmentDeltaCents\":null}", text);
        Assert.Contains("Held: order exceeds available credit of $3,000.00 by $1,140.00. There is also not enough stock of P006 (2 ordered, 0 available).", text);
    }

    [Theory]
    [InlineData("\"allowPartial\":\"true\"")]
    [InlineData("\"allowPartial\":1")]
    [InlineData("\"allowPartial\":null")]
    public async Task AllowPartialThatIsNotABooleanIsInvalidRequest(string field)
    {
        var resp = await Post("{\"customerId\":\"C002\"," + Cc79Lines + "," + field + "}");
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var error = doc.RootElement.GetProperty("error");
        Assert.Equal("INVALID_REQUEST", error.GetProperty("code").GetString());
        Assert.Equal(InvalidRequestMessage, error.GetProperty("message").GetString());
    }

    [Theory]
    [InlineData("true")]
    [InlineData("false")]
    public async Task AllowPartialWithOrderTotalIsInvalidRequest(string value)
    {
        var resp = await Post("{\"customerId\":\"C002\",\"orderTotal\":\"10.00\",\"allowPartial\":" + value + "}");
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var error = doc.RootElement.GetProperty("error");
        Assert.Equal("INVALID_REQUEST", error.GetProperty("code").GetString());
        Assert.Equal(InvalidRequestMessage, error.GetProperty("message").GetString());
    }

    [Fact]
    public async Task AmendmentThatOnlyReducesTheOrderEndsWithTheTwoNewFields()
    {
        var resp = await Post("{\"customerId\":\"C002\",\"lines\":[{\"productId\":\"P005\",\"quantity\":\"1\"}],\"originalLines\":[{\"productId\":\"P005\",\"quantity\":\"2\"}],\"asOfDate\":\"2026-12-01\"}");
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        var text = await resp.Content.ReadAsStringAsync();
        Assert.EndsWith("\"originalTotalCents\":1000000,\"amendmentDeltaCents\":-500000}", text);
        Assert.Contains("Approved: the amendment only reduces the order, from $10,000.00 to $5,000.00.", text);
        Assert.Contains("\"reasonCode\":\"AMENDMENT_REDUCES_ORDER\"", text);
    }

    private const string OneLine = "\"lines\":[{\"productId\":\"P001\",\"quantity\":\"1\"}]";

    [Theory]
    [InlineData("\"originalLines\":null")]
    [InlineData("\"originalLines\":[]")]
    [InlineData("\"originalLines\":\"P001\"")]
    [InlineData("\"originalLines\":[{\"productId\":\"P001\"}]")]
    [InlineData("\"originalLines\":[{\"productId\":\"P001\",\"quantity\":1}]")]
    [InlineData("\"originalLines\":[1]")]
    public async Task BadOriginalLinesShapeIsInvalidRequest(string field)
    {
        var resp = await Post("{\"customerId\":\"C002\"," + OneLine + "," + field + "}");
        await AssertInvalidRequest(resp);
    }

    [Fact]
    public async Task HundredAndOneOriginalLinesIsInvalidRequest()
    {
        var element = "{\"productId\":\"P001\",\"quantity\":\"1\"}";
        var resp = await Post("{\"customerId\":\"C002\"," + OneLine + ",\"originalLines\":[" + string.Join(",", Enumerable.Repeat(element, 101)) + "]}");
        await AssertInvalidRequest(resp);
    }

    [Fact]
    public async Task OriginalLinesWithOrderTotalIsInvalidRequest()
    {
        var resp = await Post("{\"customerId\":\"C002\",\"orderTotal\":\"10.00\",\"originalLines\":[{\"productId\":\"P001\",\"quantity\":\"1\"}]}");
        await AssertInvalidRequest(resp);
    }

    private static async Task AssertInvalidRequest(HttpResponseMessage resp)
    {
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var error = doc.RootElement.GetProperty("error");
        Assert.Equal("INVALID_REQUEST", error.GetProperty("code").GetString());
        Assert.Equal(InvalidRequestMessage, error.GetProperty("message").GetString());
    }

    [Fact]
    public async Task BadOriginalQuantityNamesTheOriginalLine()
    {
        var resp = await Post("{\"customerId\":\"C002\"," + OneLine + ",\"originalLines\":[{\"productId\":\"P001\",\"quantity\":\"0\"}]}");
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var error = doc.RootElement.GetProperty("error");
        Assert.Equal("INVALID_QUANTITY", error.GetProperty("code").GetString());
        Assert.Contains("original line 1", error.GetProperty("message").GetString());
    }

    [Fact]
    public async Task LinesErrorComesBeforeOriginalLinesError()
    {
        var resp = await Post("{\"customerId\":\"C002\",\"lines\":[{\"productId\":\"P001\",\"quantity\":\"0\"}],\"originalLines\":[{\"productId\":\"P001\",\"quantity\":\"0\"}]}");
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var error = doc.RootElement.GetProperty("error");
        Assert.Equal("INVALID_QUANTITY", error.GetProperty("code").GetString());
        Assert.DoesNotContain("original", error.GetProperty("message").GetString());
    }

    public static TheoryData<string> BadLineShapes() => new()
    {
        """{"customerId":"C002","orderTotal":"10.00","lines":[{"productId":"P001","quantity":"1"}]}""",
        """{"customerId":"C002"}""",
        """{"customerId":"C002","lines":null}""",
        """{"customerId":"C002","lines":[]}""",
        """{"customerId":"C002","lines":"x"}""",
        """{"customerId":"C002","lines":["x"]}""",
        """{"customerId":"C002","lines":[{"productId":"P001","quantity":10}]}""",
        """{"customerId":"C002","lines":[{"quantity":"1"}]}""",
        """{"customerId":"C002","lines":[{"productId":"P001"}]}""",
        """{"customerId":"C002","orderTotal":null,"lines":[{"productId":"P001","quantity":"1"}]}""",
        """{"customerId":"C002","lines":[{"productId":"\ud800","quantity":"1"}]}""",
        """{"customerId":"C002","lines":[{"productId":"P001","quantity":"\ud800"}]}""",
        "{\"customerId\":\"C002\",\"lines\":[" + string.Join(",", Enumerable.Repeat("""{"productId":"P003","quantity":"1"}""", 101)) + "]}",
    };

    [Theory]
    [MemberData(nameof(BadLineShapes))]
    public async Task BadLinesShapeIsInvalidRequest(string body)
    {
        var resp = await Post(body);
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        Assert.Equal("INVALID_REQUEST", ErrorCode(await resp.Content.ReadAsStringAsync()));
    }

    [Fact]
    public async Task HundredLinesArePriced()
    {
        var body = "{\"customerId\":\"C002\",\"lines\":[" +
            string.Join(",", Enumerable.Repeat("""{"productId":"P003","quantity":"1"}""", 100)) + "],\"asOfDate\":\"2026-12-01\"}";
        var resp = await Post(body);
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        var lines = doc.RootElement.GetProperty("lines");
        Assert.Equal(100, lines.GetArrayLength());
        Assert.Equal(100, lines[0].GetProperty("pricedQuantity").GetInt32());
    }

    [Theory]
    [InlineData("""{"customerId":"C002","lines":[{"productId":"P999","quantity":"1"},{"productId":"P001","quantity":"0"}],"asOfDate":"2026-12-01"}""", "UNKNOWN_PRODUCT")]
    [InlineData("""{"customerId":"C002","lines":[{"productId":"P001","quantity":"0"}],"asOfDate":"2026-02-30"}""", "INVALID_QUANTITY")]
    [InlineData("""{"customerId":"C999","lines":[{"productId":"P999","quantity":"1"}],"asOfDate":"2026-12-01"}""", "UNKNOWN_PRODUCT")]
    [InlineData("""{"customerId":"C002","lines":[{"productId":"P001","quantity":"9999"},{"productId":"P001","quantity":"1"}]}""", "INVALID_QUANTITY")]
    [InlineData("""{"customerId":"C002","lines":[{"productId":"P005","quantity":"9999"},{"productId":"P005","quantity":"9999"}]}""", "INVALID_QUANTITY")]
    public async Task LineErrorsComeBeforeDateAndCustomer(string body, string code)
    {
        var resp = await Post(body);
        Assert.Equal(HttpStatusCode.BadRequest, resp.StatusCode);
        Assert.Equal(code, ErrorCode(await resp.Content.ReadAsStringAsync()));
    }

    [Fact]
    public void BadCatalogueStopsStartUp()
    {
        var bad = Path.Combine(Path.GetTempPath(), "bad-products-" + Guid.NewGuid().ToString("N") + ".json");
        File.WriteAllText(bad, """{"products":[{"id":"","name":"x","breaks":[]}]}""");
        try
        {
            using var factory = new Factory(bad);
            Assert.ThrowsAny<Exception>(() => factory.CreateClient());
        }
        finally { File.Delete(bad); }
    }
}
