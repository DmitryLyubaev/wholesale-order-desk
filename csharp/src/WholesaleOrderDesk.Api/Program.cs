using Microsoft.Extensions.FileProviders;
using WholesaleOrderDesk.Api;
using WholesaleOrderDesk.Core;

// Options: --data <path>, --products <path>, --web <dir>, --urls <url> (command-line args feed the configuration).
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

CreditCheckEndpoints.Map(app, customers, products);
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
