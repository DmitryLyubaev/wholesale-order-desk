namespace WholesaleOrderDesk.Core;

public static class StockRules
{
    /// <summary>Walks the lines in request order, giving each what is left of its product's stock.</summary>
    public static IReadOnlyList<PricedLine> Allocate(IReadOnlyList<Product> catalogue, IReadOnlyList<PricedLine> lines)
    {
        var available = catalogue.ToDictionary(p => p.Id, p => p.AvailableQuantity);
        var left = new Dictionary<string, int>(available);
        var result = new List<PricedLine>(lines.Count);
        foreach (var line in lines)
        {
            var allocated = Math.Min(line.Quantity, left[line.ProductId]);
            left[line.ProductId] -= allocated;
            result.Add(line with { AllocatedQuantity = allocated, ShortQuantity = line.Quantity - allocated });
        }
        return result;
    }

    /// <summary>One entry per product with a short line, in order of its first line, with combined ordered quantity.</summary>
    public static IReadOnlyList<StockShortage> Shortages(IReadOnlyList<Product> catalogue, IReadOnlyList<PricedLine> allocated)
    {
        var stock = catalogue.ToDictionary(p => p.Id, p => p.AvailableQuantity);
        var ordered = new Dictionary<string, int>();
        foreach (var line in allocated)
            ordered[line.ProductId] = ordered.GetValueOrDefault(line.ProductId) + line.Quantity;

        var shortIds = allocated.Where(l => l.ShortQuantity > 0).Select(l => l.ProductId).ToHashSet();
        return allocated
            .Select(l => l.ProductId)
            .Distinct()
            .Where(shortIds.Contains)
            .Select(id => new StockShortage(id, ordered[id], stock[id]))
            .ToList();
    }
}
