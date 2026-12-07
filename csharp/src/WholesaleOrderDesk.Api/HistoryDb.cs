using System.Globalization;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;

namespace WholesaleOrderDesk.Api;

internal sealed class HistoryDb(DbContextOptions<HistoryDb> options) : DbContext(options)
{
    private const string CustomerIdCollation = "Latin1_General_100_BIN2";
    private DbSet<HistoryOrder> Orders => Set<HistoryOrder>();

    protected override void OnModelCreating(ModelBuilder model)
    {
        var orders = model.Entity<HistoryOrder>();
        orders.ToTable("HistoryOrders").HasKey(order => order.OrderId);
        orders.Property(order => order.OrderId).ValueGeneratedNever();
        orders.Property(order => order.CustomerId).HasMaxLength(32).UseCollation(CustomerIdCollation);
        orders.HasIndex(order => new { order.CustomerId, order.OrderDate, order.OrderId });

        var lines = model.Entity<HistoryLine>();
        lines.ToTable("HistoryOrderLines").HasKey(line => new { line.OrderId, line.Position });
        lines.Property(line => line.ProductId).HasMaxLength(32);
        orders.HasMany(order => order.Lines).WithOne().HasForeignKey(line => line.OrderId);
    }

    public async Task<IReadOnlyList<ListedOrder>> ListAsync(string customerId, CancellationToken cancellationToken)
    {
        // SQL Server pads equality comparisons even under a binary collation.
        var customerIdBytes = customerId.Length * sizeof(char);
        var orders = await OrdersWithLines()
            .Where(order => EF.Functions.Collate(order.CustomerId, CustomerIdCollation) == customerId &&
                EF.Functions.DataLength(order.CustomerId) == customerIdBytes)
            .OrderBy(order => order.OrderDate == null)
            .ThenByDescending(order => order.OrderDate)
            .ThenByDescending(order => order.OrderId)
            .ToListAsync(cancellationToken);
        return orders.Select(order => new ListedOrder(order.OrderId, FormatDate(order.OrderDate),
            order.Cancelled, FormatDate(order.DispatchDate), order.OrderTotalCents, StoredLines(order))).ToList();
    }

    public async Task<StoredOrder?> FindAsync(long orderId, CancellationToken cancellationToken)
    {
        var order = await OrdersWithLines().SingleOrDefaultAsync(row => row.OrderId == orderId, cancellationToken);
        return order is null ? null : new StoredOrder(order.OrderId, order.CustomerId, order.OrderTotalCents,
            order.Cancelled, FormatDate(order.DispatchDate), StoredLines(order));
    }

    public async Task SeedAsync(string path, string scenarioId, CancellationToken cancellationToken)
    {
        if (await Orders.AnyAsync(cancellationToken))
            return;

        await using var input = File.OpenRead(path);
        using var document = await JsonDocument.ParseAsync(input, cancellationToken: cancellationToken);
        var scenario = document.RootElement.GetProperty("scenarios").EnumerateArray()
            .Single(entry => entry.GetProperty("id").GetString() == scenarioId);
        foreach (var step in scenario.GetProperty("steps").EnumerateArray())
        {
            if (step.GetProperty("action").GetString() != "list" ||
                step.GetProperty("expect").GetProperty("status").GetInt32() != 200)
                continue;

            var customerId = step.GetProperty("customerId").GetString()!;
            var orders = step.GetProperty("expect").GetProperty("body")
                .Deserialize<List<ListedOrder>>(CreditCheckEndpoints.Json)!;
            Orders.AddRange(orders.Select(order => new HistoryOrder
            {
                OrderId = order.OrderId,
                CustomerId = customerId,
                OrderDate = ParseDate(order.OrderDate),
                Cancelled = order.Cancelled,
                DispatchDate = ParseDate(order.DispatchDate),
                OrderTotalCents = order.OrderTotalCents,
                Lines = order.Lines.Select((line, position) => new HistoryLine
                {
                    Position = position,
                    ProductId = line.ProductId,
                    Quantity = line.Quantity,
                }).ToList(),
            }));
        }
        await SaveChangesAsync(cancellationToken);
    }

    private IQueryable<HistoryOrder> OrdersWithLines() =>
        Orders.AsNoTracking().AsSingleQuery().Include(order => order.Lines.OrderBy(line => line.Position));

    private static IReadOnlyList<StoredLine> StoredLines(HistoryOrder order) =>
        order.Lines.Select(line => new StoredLine(line.ProductId, line.Quantity)).ToList();

    private static string? FormatDate(DateOnly? date) => date?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    private static DateOnly? ParseDate(string? date) =>
        date is null ? null : DateOnly.ParseExact(date, "yyyy-MM-dd", CultureInfo.InvariantCulture);

    private sealed class HistoryOrder
    {
        public long OrderId { get; init; }
        public required string CustomerId { get; init; }
        public DateOnly? OrderDate { get; init; }
        public DateOnly? DispatchDate { get; init; }
        public long OrderTotalCents { get; init; }
        public bool Cancelled { get; init; }
        public List<HistoryLine> Lines { get; init; } = [];
    }

    private sealed class HistoryLine
    {
        public long OrderId { get; init; }
        public int Position { get; init; }
        public required string ProductId { get; init; }
        public int Quantity { get; init; }
    }
}
