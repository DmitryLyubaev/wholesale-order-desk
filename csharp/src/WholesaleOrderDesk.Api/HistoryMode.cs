using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.FileProviders;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Api;

internal static class HistoryMode
{
    private const string DemoSql =
        @"Server=.\SQLEXPRESS;Database=WholesaleOrderDeskHistoryDemo;Integrated Security=True;Encrypt=True;TrustServerCertificate=True";

    public static async Task RunAsync(WebApplicationBuilder builder, string dataPath,
        IReadOnlyList<Customer> customers, IReadOnlyList<Product> products)
    {
        var connectionString = builder.Configuration.GetConnectionString("OrderHistory") ?? DemoSql;
        var fixtureRoot = Path.GetDirectoryName(Path.GetFullPath(dataPath))!;
        var scenarioPath = Path.GetFullPath(Path.Combine(fixtureRoot, "..", "spec", "order-scenarios.json"));
        var scenarioId = builder.Configuration["history-scenario"] ?? "OS-38";
        builder.Services.AddDbContext<HistoryDb>(options => options.UseSqlServer(connectionString)
            .UseAsyncSeeding((context, _, token) => ((HistoryDb)context).SeedAsync(scenarioPath, scenarioId, token)));

        await using var app = builder.Build();
        await using (var scope = app.Services.CreateAsyncScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<HistoryDb>();
            await db.Database.EnsureCreatedAsync(app.Lifetime.ApplicationStopping);
        }

        var webDir = builder.Configuration["web"]
            ?? Path.Combine(fixtureRoot, "..", "history-web", "dist", "order-history", "browser");
        if (Directory.Exists(webDir))
        {
            var files = new PhysicalFileProvider(Path.GetFullPath(webDir));
            app.Lifetime.ApplicationStopped.Register(files.Dispose);
            app.UseDefaultFiles(new DefaultFilesOptions { FileProvider = files, RequestPath = "/history" });
            app.UseStaticFiles(new StaticFileOptions { FileProvider = files, RequestPath = "/history" });
        }

        var json = CreditCheckEndpoints.Json;
        app.MapGet("/api/customers", () => Results.Json(customers.Select(c => new { c.Id, c.Name }), json));
        app.MapGet("/api/products", () => Results.Json(products, json));
        app.MapGet("/api/customers/{customerId}/orders", (string customerId, HistoryDb db, CancellationToken token) =>
            OrderEndpoints.Guard(async () =>
            {
                if (CreditCheckEndpoints.FindCustomer(customers, customerId, out var customer) is { } error)
                    return error;
                return Results.Json(await db.ListAsync(customer.Id, token), json);
            }));
        app.MapGet("/api/orders/{id}", (string id, HistoryDb db, CancellationToken token) =>
            OrderEndpoints.Guard(async () =>
            {
                if (!OrderStore.TryParseOrderId(id, out var orderId))
                    return OrderEndpoints.NotFound();
                var order = await db.FindAsync(orderId, token);
                return order is null ? OrderEndpoints.NotFound() : Results.Json(order, json);
            }));
        await app.RunAsync();
    }
}
