using System.Text.Json;

namespace WholesaleOrderDesk.Core;

public static class ProductStore
{
    /// <summary>Loads the catalogue in file order. Throws <see cref="ProductDataException"/> on any problem.</summary>
    public static IReadOnlyList<Product> Load(string path)
    {
        string json;
        try { json = File.ReadAllText(path); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            throw new ProductDataException($"Cannot read product data file '{path}': {ex.Message}");
        }

        try
        {
            using var doc = JsonDocument.Parse(json);
            var products = new List<Product>();
            var seen = new HashSet<string>(StringComparer.Ordinal);
            foreach (var p in Prop(doc.RootElement, "products", "root").EnumerateArray())
            {
                var index = products.Count + 1;
                var id = Str(p, "id", $"product {index}");
                if (id.Length == 0)
                    throw new ProductDataException($"'id' in product {index} must not be empty.");
                if (!seen.Add(id))
                    throw new ProductDataException($"Duplicate product id '{id}'.");
                var name = Str(p, "name", $"product {id}");
                if (name.Length == 0)
                    throw new ProductDataException($"'name' in product {id} must not be empty.");
                products.Add(new Product(id, name, AvailableOf(p, id), BreaksOf(p, id)));
            }
            return products;
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or FormatException)
        {
            throw new ProductDataException($"Invalid product data in '{path}': {ex.Message}");
        }
    }

    private static int AvailableOf(JsonElement product, string id)
    {
        var where = $"product {id}";
        var v = Prop(product, "availableQuantity", where);
        if (v.ValueKind != JsonValueKind.Number || !v.TryGetInt32(out var n) || n < 0 || n > PricingRules.MaxQuantity)
            throw new ProductDataException($"'availableQuantity' in {where} must be an integer from 0 to {PricingRules.MaxQuantity}.");
        return n;
    }

    private static List<PriceBreak> BreaksOf(JsonElement product, string id)
    {
        var where = $"product {id}";
        var breaks = new List<PriceBreak>();
        foreach (var b in Prop(product, "breaks", where).EnumerateArray())
        {
            var min = Long(b, "minQuantity", where);
            var price = Long(b, "unitPriceCents", where);
            if (breaks.Count == 0 && min != 1)
                throw new ProductDataException($"First 'minQuantity' in {where} must be 1.");
            if (min > PricingRules.MaxQuantity || (breaks.Count > 0 && min <= breaks[^1].MinQuantity))
                throw new ProductDataException(
                    $"'minQuantity' values in {where} must strictly increase and not exceed {PricingRules.MaxQuantity}.");
            if (price < 1 || price > PricingRules.MaxOrderTotalCents)
                throw new ProductDataException(
                    $"'unitPriceCents' in {where} must be from 1 to {PricingRules.MaxOrderTotalCents}.");
            breaks.Add(new PriceBreak((int)min, price));
        }
        if (breaks.Count == 0)
            throw new ProductDataException($"'breaks' in {where} must not be empty.");
        return breaks;
    }

    private static JsonElement Prop(JsonElement e, string name, string where)
    {
        if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty(name, out var v))
            throw new ProductDataException($"Missing '{name}' in {where}.");
        return v;
    }

    private static string Str(JsonElement e, string name, string where)
    {
        var v = Prop(e, name, where);
        if (v.ValueKind != JsonValueKind.String)
            throw new ProductDataException($"'{name}' in {where} must be a string.");
        return v.GetString()!;
    }

    private static long Long(JsonElement e, string name, string where)
    {
        var v = Prop(e, name, where);
        if (v.ValueKind != JsonValueKind.Number || !v.TryGetInt64(out var n))
            throw new ProductDataException($"'{name}' in {where} must be an integer.");
        return n;
    }
}
