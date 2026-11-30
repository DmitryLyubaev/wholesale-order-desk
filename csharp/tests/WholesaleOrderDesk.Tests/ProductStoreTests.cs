using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class ProductStoreTests
{
    private static string WriteTemp(string text)
    {
        var path = Path.GetTempFileName();
        File.WriteAllText(path, text);
        return path;
    }

    private static string Catalogue(string productsJson) => "{\"products\":[" + productsJson + "]}";

    private static string Product(string breaksJson, string id = "P1", string name = "n", string available = "4") =>
        $"{{\"id\":\"{id}\",\"name\":\"{name}\"," +
        (available.Length == 0 ? "" : $"\"availableQuantity\":{available},") +
        $"\"breaks\":{breaksJson}}}";

    private static string RealCataloguePath()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir != null)
        {
            var candidate = Path.Combine(dir.FullName, "data", "products.json");
            if (File.Exists(candidate)) return candidate;
            dir = dir.Parent;
        }
        throw new FileNotFoundException("data/products.json not found");
    }

    [Fact]
    public void LoadsSixProductsFromSharedFile()
    {
        var products = ProductStore.Load(RealCataloguePath());
        Assert.Equal(6, products.Count);
        Assert.Equal("P001", products[0].Id);
        Assert.Equal([new PriceBreak(1, 1200), new PriceBreak(10, 1050), new PriceBreak(50, 900)],
            products[0].Breaks);
        Assert.Equal("P005", products[4].Id);
        Assert.Equal(60, products[0].AvailableQuantity);
        Assert.Equal(4, products.Single(p => p.Id == "P004").AvailableQuantity);
        Assert.Equal(0, products.Single(p => p.Id == "P006").AvailableQuantity);
    }

    public static TheoryData<string> BadAvailable => ["", "-1", "10000", "\"4\"", "1.5"];

    [Theory]
    [MemberData(nameof(BadAvailable))]
    public void BadAvailableQuantityThrowsNamingTheProduct(string available)
    {
        var path = WriteTemp(Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":100}]", available: available)));
        try
        {
            var ex = Assert.Throws<ProductDataException>(() => ProductStore.Load(path));
            Assert.Contains("P1", ex.Message);
        }
        finally { File.Delete(path); }
    }

    [Theory]
    [InlineData("0", 0)]
    [InlineData("9999", 9999)]
    public void AvailableQuantityBoundsLoad(string available, int expected)
    {
        var path = WriteTemp(Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":100}]", available: available)));
        try { Assert.Equal(expected, Assert.Single(ProductStore.Load(path)).AvailableQuantity); }
        finally { File.Delete(path); }
    }

    [Fact]
    public void MissingFileThrowsProductDataException()
    {
        var path = Path.Combine(Path.GetTempPath(), "no-such-products.json");
        Assert.Throws<ProductDataException>(() => ProductStore.Load(path));
    }

    [Fact]
    public void MalformedJsonThrowsProductDataException()
    {
        var path = WriteTemp("{not json");
        try { Assert.Throws<ProductDataException>(() => ProductStore.Load(path)); }
        finally { File.Delete(path); }
    }

    public static TheoryData<string> BadCatalogues =>
    [
        Catalogue(Product("[{\"minQuantity\":5,\"unitPriceCents\":100}]")),
        Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":100},{\"minQuantity\":10,\"unitPriceCents\":90},{\"minQuantity\":10,\"unitPriceCents\":80}]")),
        Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":100},{\"minQuantity\":10000,\"unitPriceCents\":90}]")),
        Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":0}]")),
        Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":100000000000}]")),
        Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":\"1200\"}]")),
        Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":12.5}]")),
        Catalogue(Product("[{\"minQuantity\":1.0,\"unitPriceCents\":100}]")),
        Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":100}]") + "," +
                  Product("[{\"minQuantity\":1,\"unitPriceCents\":100}]", name: "m")),
        Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":100}]", name: "")),
        Catalogue(Product("[{\"minQuantity\":1,\"unitPriceCents\":100}]", id: "")),
        Catalogue(Product("[]")),
        Catalogue("{\"id\":\"P1\",\"name\":\"n\"}"),
    ];

    [Theory]
    [MemberData(nameof(BadCatalogues))]
    public void InvalidCatalogueThrowsNamingTheProduct(string json)
    {
        var path = WriteTemp(json);
        try
        {
            var ex = Assert.Throws<ProductDataException>(() => ProductStore.Load(path));
            Assert.True(ex.Message.Contains("P1") || ex.Message.Contains("product 1"), ex.Message);
        }
        finally { File.Delete(path); }
    }
}
