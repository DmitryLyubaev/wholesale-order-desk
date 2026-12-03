namespace WholesaleOrderDesk.Core;

public static class PricingRules
{
    public const int MaxQuantity = 9999;
    public const long MaxOrderTotalCents = 99_999_999_999;

    /// <summary>Accepts one to four ASCII digits worth 1 to 9999; leading zeros are fine.</summary>
    public static bool TryParseQuantity(string? text, out int quantity)
    {
        quantity = 0;
        if (text is null || text.Length is < 1 or > 4) return false;
        var value = 0;
        foreach (var ch in text)
        {
            if (ch is < '0' or > '9') return false;
            value = value * 10 + (ch - '0');
        }
        if (value < 1) return false;
        quantity = value;
        return true;
    }

    /// <summary>The last break whose minimum the quantity has reached; the first break always applies.</summary>
    public static PriceBreak ReachedBreak(Product p, int quantity)
    {
        var reached = p.Breaks[0];
        foreach (var b in p.Breaks.Skip(1))
            if (quantity >= b.MinQuantity) reached = b;
        return reached;
    }

    public static PricingResult Price(IReadOnlyList<Product> catalogue, IReadOnlyList<OrderLineInput> lines)
    {
        var byId = catalogue.ToDictionary(p => p.Id, StringComparer.Ordinal);

        var resolved = new List<(Product Product, int Quantity)>(lines.Count);
        for (var i = 0; i < lines.Count; i++)
        {
            if (!TryParseQuantity(lines[i].Quantity, out var quantity))
                return Failure(PricingError.InvalidQuantity, i + 1);
            if (lines[i].ProductId is not { } id || !byId.TryGetValue(id, out var product))
                return Failure(PricingError.UnknownProduct, i + 1);
            resolved.Add((product, quantity));
        }

        var combined = new Dictionary<string, int>(StringComparer.Ordinal);
        for (var i = 0; i < resolved.Count; i++)
        {
            var (product, quantity) = resolved[i];
            var running = combined.GetValueOrDefault(product.Id) + quantity;
            if (running > MaxQuantity) return Failure(PricingError.InvalidQuantity, i + 1);
            combined[product.Id] = running;
        }

        var priced = new List<PricedLine>(resolved.Count);
        long total = 0;
        foreach (var (product, quantity) in resolved)
        {
            var pricedQuantity = combined[product.Id];
            var brk = ReachedBreak(product, pricedQuantity);
            var lineTotal = quantity * brk.UnitPriceCents;
            if (lineTotal > MaxOrderTotalCents) return Failure(PricingError.OrderTotalTooLarge, 0);
            total += lineTotal;
            if (total > MaxOrderTotalCents) return Failure(PricingError.OrderTotalTooLarge, 0);
            priced.Add(new PricedLine(product.Id, product.Name, quantity, pricedQuantity,
                brk.UnitPriceCents, brk.MinQuantity, lineTotal, 0, 0));
        }
        return new PricingResult(PricingError.None, 0, priced, total);
    }

    private static PricingResult Failure(PricingError error, int line) => new(error, line, [], 0);
}
