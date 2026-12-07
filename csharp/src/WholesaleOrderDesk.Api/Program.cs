using Microsoft.Extensions.FileProviders;
using WholesaleOrderDesk.Api;
using WholesaleOrderDesk.Core;

// Options: --data <path>, --products <path>, --db <path> (default orders-csharp.db beside the customers file),
// --web <dir>, --urls <url> (command-line args feed the configuration), and the bare switch --allow-reset,
// which enables POST /api/test/reset (the configuration value allow-reset=true does the same).
var allowResetSwitch = args.Contains("--allow-reset");
args = args.Where(a => a != "--allow-reset").ToArray();
var builder = WebApplication.CreateBuilder(args);
if (string.IsNullOrEmpty(builder.Configuration["urls"]))
    builder.WebHost.UseUrls("http://localhost:5101");

builder.Services.AddCors(o => o.AddDefaultPolicy(p => p
    .WithOrigins("http://localhost:5101", "http://localhost:5102")
    .AllowAnyHeader()
    .AllowAnyMethod()));

var dataPath = builder.Configuration["data"]
    ?? CustomerStore.FindDefaultDataPath(Directory.GetCurrentDirectory())
    ?? Path.Combine("data", "customers.json");

IReadOnlyList<Customer> customers;
try
{
    customers = CustomerStore.Load(dataPath);
}
catch (CustomerDataException ex)
{
    Console.Error.WriteLine($"Cannot load customer data from {dataPath}: {ex.Message}");
    return 1;
}

var productsPath = builder.Configuration["products"]
    ?? Path.Combine(Path.GetDirectoryName(Path.GetFullPath(dataPath))!, "products.json");

IReadOnlyList<Product> products;
try
{
    products = ProductStore.Load(productsPath);
}
catch (ProductDataException ex)
{
    Console.Error.WriteLine($"Cannot load product data from {productsPath}: {ex.Message}");
    return 1;
}

if (builder.Configuration.GetValue<bool>("history"))
{
    await HistoryMode.RunAsync(builder, dataPath, customers, products);
    return 0;
}

var dbPath = builder.Configuration["db"]
    ?? Path.Combine(Path.GetDirectoryName(Path.GetFullPath(dataPath))!, "orders-csharp.db");
var allowReset = allowResetSwitch
    || string.Equals(builder.Configuration["allow-reset"], "true", StringComparison.OrdinalIgnoreCase);

var store = new OrderStore(dbPath);
try
{
    store.EnsureCreated();
}
catch (Exception ex) when (ex is Microsoft.Data.Sqlite.SqliteException or IOException or UnauthorizedAccessException)
{
    Console.Error.WriteLine($"Cannot open the order store at {dbPath}: {ex.Message}");
    return 1;
}

var app = builder.Build();
app.UseCors();

var webDir = builder.Configuration["web"] ?? FindWebDir(Directory.GetCurrentDirectory());
if (webDir is not null && Directory.Exists(webDir))
{
    var files = new PhysicalFileProvider(Path.GetFullPath(webDir));
    app.UseDefaultFiles(new DefaultFilesOptions { FileProvider = files });
    app.UseStaticFiles(new StaticFileOptions { FileProvider = files });
}
else
{
    app.Logger.LogWarning("Web directory '{WebDir}' not found; static files are not served.", webDir ?? "web");
}

CreditCheckEndpoints.Map(app, customers, products, store);
OrderEndpoints.Map(app, customers, products, store, allowReset);
app.Run();
return 0;

static string? FindWebDir(string startDir)
{
    for (var dir = new DirectoryInfo(startDir); dir != null; dir = dir.Parent)
    {
        var candidate = Path.Combine(dir.FullName, "web");
        if (Directory.Exists(candidate)) return candidate;
    }
    return null;
}

public partial class Program;
