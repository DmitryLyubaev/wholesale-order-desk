using System.Net;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Data.SqlClient;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.History.SqlServerTests;

public sealed class SavedOrderHistoryTests
{
    [Theory]
    [InlineData("OS-28")]
    [InlineData("OS-29")]
    [InlineData("OS-30")]
    [InlineData("OS-38")]
    public async Task ListAndDetailMatchSharedScenario(string scenarioId)
    {
        await using var factory = new HistoryFactory(scenarioId);
        using var client = factory.CreateClient();
        var scenario = JsonNode.Parse(await File.ReadAllTextAsync(factory.ScenarioPath))!["scenarios"]!
            .AsArray().Single(entry => (string?)entry!["id"] == scenarioId);
        var lists = scenario!["steps"]!.AsArray().Where(step => (string?)step!["action"] == "list").ToArray();
        Assert.NotEmpty(lists);

        foreach (var step in lists)
        {
            var customerId = (string)step!["customerId"]!;
            var expected = step["expect"]!;
            using var response = await client.GetAsync($"/api/customers/{customerId}/orders");
            var actual = await ReadAsync(response);
            Assert.Equal((int)expected["status"]!, (int)response.StatusCode);
            if (response.StatusCode == HttpStatusCode.NotFound)
            {
                Assert.Equal((string?)expected["errorCode"], (string?)actual["error"]!["code"]);
                continue;
            }

            var orders = expected["body"]!.AsArray();
            Assert.True(JsonNode.DeepEquals(orders, actual), $"Expected {orders}, got {actual}");
            foreach (var row in orders)
            {
                var detail = row!.DeepClone().AsObject();
                detail.Remove("orderDate");
                detail["customerId"] = customerId;
                using var read = await client.GetAsync($"/api/orders/{row["orderId"]}");
                read.EnsureSuccessStatusCode();
                var actualDetail = await ReadAsync(read);
                Assert.True(JsonNode.DeepEquals(detail, actualDetail), $"Expected {detail}, got {actualDetail}");
            }
        }
    }

    [Fact]
    public async Task OrdersUndatedRowsLastAndFiltersCustomerIdsExactly()
    {
        await using var factory = new HistoryFactory("OS-28");
        using var client = factory.CreateClient();
        using var ready = await client.GetAsync("/api/customers/C002/orders");
        ready.EnsureSuccessStatusCode();

        await using var sql = new SqlConnection(factory.ConnectionString);
        await sql.OpenAsync();
        await using var insert = sql.CreateCommand();
        insert.CommandText = """
            INSERT INTO HistoryOrders (OrderId, CustomerId, OrderTotalCents, Cancelled)
                VALUES (12, 'C002', 3049, 0), (13, 'C002', 1999, 0), (14, 'c002', 1999, 0), (15, 'C002 ', 1999, 0);
            INSERT INTO HistoryOrderLines (OrderId, Position, ProductId, Quantity)
                VALUES (12, 1, 'P003', 1), (12, 0, 'P001', 1), (13, 0, 'P003', 1);
            """;
        await insert.ExecuteNonQueryAsync();

        using var list = await client.GetAsync("/api/customers/C002/orders");
        var rows = (await ReadAsync(list)).AsArray();
        Assert.Equal(new long[] { 2, 3, 1, 13, 12 }, rows.Select(row => (long)row!["orderId"]!));
        Assert.Null(rows[4]!["orderDate"]);
        Assert.Equal(3049L, (long)rows[4]!["orderTotalCents"]!);
        Assert.Equal(new[] { "P001", "P003" }, rows[4]!["lines"]!.AsArray().Select(line => (string?)line!["productId"]));

        using var detail = await client.GetAsync("/api/orders/12");
        var order = await ReadAsync(detail);
        Assert.Equal(3049L, (long)order["orderTotalCents"]!);
        Assert.True(JsonNode.DeepEquals(rows[4]!["lines"], order["lines"]));

        using var missing = await client.GetAsync("/api/orders/9999");
        Assert.Equal(HttpStatusCode.NotFound, missing.StatusCode);
        Assert.Equal("ORDER_NOT_FOUND", (string?)(await ReadAsync(missing))["error"]!["code"]);
        using var write = await client.PostAsync("/api/orders", null);
        Assert.Equal(HttpStatusCode.NotFound, write.StatusCode);
    }

    [Fact]
    public async Task ReadFailuresUseTheExistingStorageErrorContract()
    {
        await using var factory = new HistoryFactory("OS-38");
        using var client = factory.CreateClient();
        using var ready = await client.GetAsync("/api/orders/1");
        ready.EnsureSuccessStatusCode();

        await using var sql = new SqlConnection(factory.ConnectionString);
        await sql.OpenAsync();
        await using var hideTable = sql.CreateCommand();
        hideTable.CommandText = "EXEC sp_rename 'HistoryOrderLines', 'HiddenHistoryOrderLines';";
        await hideTable.ExecuteNonQueryAsync();

        using var response = await client.GetAsync("/api/orders/1");
        Assert.Equal(HttpStatusCode.InternalServerError, response.StatusCode);
        var error = (await ReadAsync(response))["error"]!;
        Assert.Equal("STORAGE_ERROR", (string?)error["code"]);
        Assert.Equal("The order store could not be read or written.", (string?)error["message"]);
    }

    private static async Task<JsonNode> ReadAsync(HttpResponseMessage response) =>
        JsonNode.Parse(await response.Content.ReadAsStringAsync())!;

    private sealed class HistoryFactory : WebApplicationFactory<Program>
    {
        private readonly string _data = CustomerStore.FindDefaultDataPath(AppContext.BaseDirectory)
            ?? throw new InvalidOperationException("data/customers.json was not found.");
        private readonly string _scenarioId;
        private readonly string _database = $"WodHistoryTest_{Guid.NewGuid():N}";
        private readonly SqlConnectionStringBuilder _connection;

        public HistoryFactory(string scenarioId)
        {
            _scenarioId = scenarioId;
            _connection = new SqlConnectionStringBuilder(Environment.GetEnvironmentVariable("WOD_HISTORY_TEST_SQL")
                ?? @"Server=.\SQLEXPRESS;Integrated Security=True;Encrypt=True;TrustServerCertificate=True")
            {
                InitialCatalog = _database,
                Pooling = false,
            };
        }

        public string ScenarioPath => Path.GetFullPath(Path.Combine(Path.GetDirectoryName(_data)!, "..", "spec", "order-scenarios.json"));
        public string ConnectionString => _connection.ConnectionString;

        protected override void ConfigureWebHost(IWebHostBuilder builder)
        {
            builder.UseSetting("data", _data);
            builder.UseSetting("history", "true");
            builder.UseSetting("history-scenario", _scenarioId);
            builder.UseSetting("ConnectionStrings:OrderHistory", ConnectionString);
            builder.UseSetting("db", Path.Combine(Path.GetTempPath(), $"{_database}.db"));
        }

        public override async ValueTask DisposeAsync()
        {
            await base.DisposeAsync();
            var admin = new SqlConnectionStringBuilder(ConnectionString) { InitialCatalog = "master" };
            await using var sql = new SqlConnection(admin.ConnectionString);
            await sql.OpenAsync();
            await using var drop = sql.CreateCommand();
            drop.CommandText = $"DROP DATABASE IF EXISTS [{_database}];";
            await drop.ExecuteNonQueryAsync();
            File.Delete(Path.Combine(Path.GetTempPath(), $"{_database}.db"));
        }
    }
}
