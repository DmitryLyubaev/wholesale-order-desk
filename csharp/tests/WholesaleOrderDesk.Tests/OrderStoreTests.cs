using Microsoft.Data.Sqlite;
using WholesaleOrderDesk.Api;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public sealed class OrderStoreTests : IDisposable
{
    private readonly string _path = Path.Combine(Path.GetTempPath(), $"wod-store-{Guid.NewGuid():N}.db");
    private readonly OrderStore _store;

    public OrderStoreTests()
    {
        _store = new OrderStore(_path);
        _store.EnsureCreated();
    }

    public void Dispose()
    {
        foreach (var file in new[] { _path, _path + "-journal", _path + "-wal", _path + "-shm" })
            if (File.Exists(file)) File.Delete(file);
    }

    private static readonly IReadOnlyList<StoredLine> One = [new("P001", 20)];

    [Fact]
    public void SavesNumberFromOne()
    {
        Assert.Equal(1, _store.Save("C002", 21000, One, "2026-12-01"));
        Assert.Equal(2, _store.Save("C002", 21000, One, "2026-12-01"));
    }

    [Fact]
    public void ResetRestartsNumbering()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Reset();
        Assert.Null(_store.Load(1));
        Assert.Equal(1, _store.Save("C002", 21000, One, "2026-12-01"));
    }

    [Fact]
    public void RunsOnSqlite3()
    {
        using var connection = new Microsoft.Data.Sqlite.SqliteConnection($"Data Source={_path};Pooling=False");
        connection.Open();
        using var command = connection.CreateCommand();
        command.CommandText = "SELECT sqlite_version()";
        Assert.StartsWith("3.", (string)command.ExecuteScalar()!);
    }

    [Fact]
    public void MissingOrderIsNull() => Assert.Null(_store.Load(7));

    [Fact]
    public void SplitLinesRoundTripInOrder()
    {
        IReadOnlyList<StoredLine> lines = [new("P001", 12), new("P001", 8), new("P003", 5)];
        var id = _store.Save("C002", 30995, lines, "2026-12-01");
        var order = _store.Load(id)!;
        Assert.Equal(id, order.OrderId);
        Assert.Equal("C002", order.CustomerId);
        Assert.Equal(30995, order.OrderTotalCents);
        Assert.False(order.Cancelled);
        Assert.Equal(lines, order.Lines);
    }

    [Fact]
    public void ReplaceChangesLinesAndTotalOnly()
    {
        var id = _store.Save("C002", 31500, [new("P001", 30), new("P003", 1)], "2026-12-01");
        _store.Replace(id, 21000, One);
        var order = _store.Load(id)!;
        Assert.Equal("C002", order.CustomerId);
        Assert.Equal(21000, order.OrderTotalCents);
        Assert.Equal(One, order.Lines);
    }

    [Fact]
    public void EnsureCreatedIsRepeatable()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.EnsureCreated();
        Assert.NotNull(_store.Load(1));
    }

    [Fact]
    public void OpenOrdersSumCustomerTotalsAndEveryCustomersQuantities()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Save("C002", 22595, [new("P001", 12), new("P003", 5)], "2026-12-01");
        _store.Save("C004", 42000, [new("P001", 40)], "2026-12-01");
        var open = _store.ReadOpenOrders("C002", null);
        Assert.Equal(43595, open.CreditCents);
        Assert.Equal(new Dictionary<string, int> { ["P001"] = 72, ["P003"] = 5 }, open.Quantities);
        Assert.Equal(42000, _store.ReadOpenOrders("C004", null).CreditCents);
        var other = _store.ReadOpenOrders("C001", null);
        Assert.Equal(0, other.CreditCents);
        Assert.Equal(72, other.Quantities["P001"]);
    }

    [Fact]
    public void OpenOrdersLeaveOutTheExcludedOrder()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Save("C002", 22595, [new("P001", 12), new("P003", 5)], "2026-12-01");
        var open = _store.ReadOpenOrders("C002", 2);
        Assert.Equal(21000, open.CreditCents);
        Assert.Equal(new Dictionary<string, int> { ["P001"] = 20 }, open.Quantities);
    }

    [Fact]
    public void EmptyStoreHasNoOpenOrders()
    {
        var open = _store.ReadOpenOrders("C002", null);
        Assert.Equal(0, open.CreditCents);
        Assert.Empty(open.Quantities);
    }

    [Fact]
    public void CancelledOrderFreesStockOtherCustomersStillHold()
    {
        // Review Focus 4: C004's P001 x 40 is open; C002's P001 x 10 is cancelled.
        _store.Save("C004", 42000, [new("P001", 40)], "2026-12-01");
        _store.Save("C002", 10500, [new("P001", 10)], "2026-12-01");
        Assert.Equal(CancelResult.Cancelled, _store.Cancel(2, out _));
        var open = _store.ReadOpenOrders("C002", null);
        Assert.Equal(0, open.CreditCents);
        Assert.Equal(new Dictionary<string, int> { ["P001"] = 40 }, open.Quantities);

        var result = CreditRules.CheckPricedOrder(Fixtures.Customer("C002"), Fixtures.Products,
            Fixtures.Priced(("P001", "21")), Fixtures.Dec1, false, open);
        Assert.Equal(300000, result.AvailableCreditCents);
        Assert.Equal("Held: not enough stock of P001 (21 ordered, 20 available, 40 on open orders).", result.ReasonText);
    }

    [Fact]
    public void CancelThenCancelAgain()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        Assert.Equal(CancelResult.Cancelled, _store.Cancel(1, out var order));
        AssertStored(order, 1, 21000, cancelled: true, One);
        Assert.Equal(CancelResult.AlreadyCancelled, _store.Cancel(1, out order));
        AssertStored(order, 1, 21000, cancelled: true, One);
    }

    [Fact]
    public void CancellingMissingOrderIsNotFound()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        Assert.Equal(CancelResult.NotFound, _store.Cancel(5, out var order));
        Assert.Null(order);
        Assert.False(_store.Load(1)!.Cancelled);
    }

    [Fact]
    public void CancelledOrderLoadsCancelled()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Cancel(1, out _);
        AssertStored(_store.Load(1), 1, 21000, cancelled: true, One);
        Assert.False(_store.Load(2)!.Cancelled);
    }

    [Fact]
    public void NumberingContinuesAfterCancellingNewestOs21()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        Assert.Equal(2, _store.Save("C002", 9995, [new("P003", 5)], "2026-12-01"));
        _store.Cancel(2, out _);
        Assert.Equal(3, _store.Save("C002", 9995, [new("P003", 5)], "2026-12-01"));
        Assert.True(_store.Load(2)!.Cancelled);
    }

    [Fact]
    public void ResetClearsCancellations()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Cancel(1, out _);
        _store.Reset();
        Assert.Equal(1, _store.Save("C002", 21000, One, "2026-12-01"));
        Assert.False(_store.Load(1)!.Cancelled);
    }

    [Fact]
    public void ReleaseSevenFileIsUpgraded()
    {
        // Review Focus 3: a file written by release 7 has orders and order_lines only.
        var path = Path.Combine(Path.GetTempPath(), $"wod-store-r7-{Guid.NewGuid():N}.db");
        try
        {
            using (var connection = new SqliteConnection($"Data Source={path};Pooling=False"))
            {
                connection.Open();
                using var command = connection.CreateCommand();
                command.CommandText =
                    "CREATE TABLE orders (order_id INTEGER PRIMARY KEY, customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL);" +
                    "CREATE TABLE order_lines (order_id INTEGER NOT NULL REFERENCES orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no));" +
                    "INSERT INTO orders VALUES (1, 'C002', 21000);" +
                    "INSERT INTO order_lines VALUES (1, 1, 'P001', 20);";
                command.ExecuteNonQuery();
            }
            var store = new OrderStore(path);
            store.EnsureCreated();
            AssertStored(store.Load(1), 1, 21000, cancelled: false, One);
            var open = store.ReadOpenOrders("C002", null);
            Assert.Equal(21000, open.CreditCents);
            Assert.Equal(20, open.Quantities["P001"]);
            Assert.Equal(CancelResult.Cancelled, store.Cancel(1, out _));
            Assert.Equal(0, store.ReadOpenOrders("C002", null).CreditCents);
        }
        finally
        {
            foreach (var file in new[] { path, path + "-journal" })
                if (File.Exists(file)) File.Delete(file);
        }
    }

    [Fact]
    public void WriteTransactionSeesItsOwnWrites()
    {
        var (id, open) = _store.InWriteTransaction(tx => (tx.Save("C002", 21000, One, "2026-12-01"), tx.ReadOpenOrders("C002", null)));
        Assert.Equal(1, id);
        Assert.Equal(21000, open.CreditCents);
        Assert.Equal(21000, _store.Load(1)!.OrderTotalCents);
    }

    [Fact]
    public void FailedWriteTransactionWritesNothingAndReleasesTheFile()
    {
        Assert.Throws<InvalidOperationException>(() => _store.InWriteTransaction<long>(tx =>
        {
            tx.Save("C002", 21000, One, "2026-12-01");
            throw new InvalidOperationException("stop");
        }));
        Assert.Null(_store.Load(1));
        Assert.Equal(1, new OrderStore(_path).Save("C002", 21000, One, "2026-12-01"));
    }

    [Fact]
    public void ConcurrentChecksOnlyOneSaveApproved()
    {
        // Review Focus 2: each thread saves C002 P003 x 100 ($1,999.00) through its own store. The open orders
        // are read inside the write transaction, so the second writer waits and then sees the first one's order.
        var customer = Fixtures.Customer("C002");
        var priced = Fixtures.Priced(("P003", "100"));
        using var start = new Barrier(2);
        var outcomes = new (long? OrderId, CreditCheckResult Result)[2];
        var errors = new Exception?[2];
        var threads = Enumerable.Range(0, 2).Select(i => new Thread(() =>
        {
            try
            {
                var store = new OrderStore(_path);
                start.SignalAndWait();
                outcomes[i] = store.InWriteTransaction(tx =>
                {
                    var result = CreditRules.CheckPricedOrder(customer, Fixtures.Products, priced, Fixtures.Dec1, false,
                        tx.ReadOpenOrders(customer.Id, null));
                    long? id = result.Decision == "approve"
                        ? tx.Save(customer.Id, result.OrderTotalCents, [new("P003", 100)], "2026-12-01")
                        : null;
                    return (id, result);
                });
            }
            catch (Exception e)
            {
                errors[i] = e;
            }
        })).ToList();
        threads.ForEach(t => t.Start());
        threads.ForEach(t => t.Join());

        Assert.All(errors, Assert.Null);
        var approved = Assert.Single(outcomes, o => o.OrderId is not null);
        var held = Assert.Single(outcomes, o => o.OrderId is null);
        Assert.Equal(1, approved.OrderId);
        Assert.Equal("Approved: order is within available credit of $3,000.00.", approved.Result.ReasonText);
        Assert.Equal("Held: order exceeds available credit of $1,001.00 ($1,999.00 on open orders) by $998.00.",
            held.Result.ReasonText);
        Assert.Null(_store.Load(2));
    }

    // ---- release 11: dispatch

    private (DispatchResult Result, StoredOrder? Order, string Message) Dispatch(OrderStore store, long id, string date) =>
        store.InWriteTransaction(tx =>
        {
            var result = tx.Dispatch(id, DateOnly.Parse(date), Fixtures.Products, out var order, out var message);
            return (result, order, message);
        });

    private (DispatchResult Result, StoredOrder? Order, string Message) Dispatch(long id, string date) => Dispatch(_store, id, date);

    [Fact]
    public void DispatchMovesTheOrderFromOpenToInvoice()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        var (result, order, _) = Dispatch(1, "2026-12-01");
        Assert.Equal(DispatchResult.Dispatched, result);
        Assert.Equal("2026-12-01", order!.DispatchDate);
        Assert.Equal("2026-12-01", _store.Load(1)!.DispatchDate);

        var open = _store.ReadOpenOrders("C002", null);
        Assert.Equal(0, open.CreditCents);
        Assert.Empty(open.Quantities);
        var invoice = Assert.Single(open.DispatchedInvoices);
        Assert.Equal(new Invoice("ORD-1", 21000, InvoiceStatus.Open, new DateOnly(2026, 12, 31)), invoice);
        Assert.Equal(20, open.DispatchedQuantities["P001"]);
        // Another customer sees the quantities but not the invoice.
        var other = _store.ReadOpenOrders("C001", null);
        Assert.Empty(other.DispatchedInvoices);
        Assert.Equal(20, other.DispatchedQuantities["P001"]);
    }

    [Theory]
    [InlineData("2026-12-01", "2026-12-31")]
    [InlineData("2026-12-31", "2027-01-30")]
    [InlineData("2028-02-15", "2028-03-16")]
    public void InvoiceIsDueThirtyDaysAfterDispatch(string dispatched, string due)
    {
        _store.Save("C002", 21000, One, "2020-01-01");
        Dispatch(1, dispatched);
        Assert.Equal(DateOnly.Parse(due), _store.ReadOpenOrders("C002", null).DispatchedInvoices.Single().DueDate);
    }

    [Fact]
    public void InvoiceIdsAreNotPaddedAndOrderedByNumber()
    {
        for (var i = 0; i < 12; i++) _store.Save("C002", 100, [new("P003", 1)], "2026-12-01");
        foreach (var id in new long[] { 12, 2 }) Dispatch(id, "2026-12-01");
        Assert.Equal(["ORD-2", "ORD-12"], _store.ReadOpenOrders("C002", null).DispatchedInvoices.Select(i => i.Id));
    }

    [Fact]
    public void ExcludingAnOrderNeverLeavesOutDispatchedOnes()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Save("C002", 9995, [new("P003", 5)], "2026-12-01");
        Dispatch(1, "2026-12-01");
        var open = _store.ReadOpenOrders("C002", 1);
        Assert.Equal(9995, open.CreditCents);
        Assert.Single(open.DispatchedInvoices);
        Assert.Equal(20, open.DispatchedQuantities["P001"]);
    }

    [Fact]
    public void DispatchRefusals()
    {
        Assert.Equal(DispatchResult.NotFound, Dispatch(1, "2026-12-01").Result);

        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Cancel(1, out _);
        var cancelled = Dispatch(1, "2026-12-01");
        Assert.Equal(DispatchResult.Cancelled, cancelled.Result);
        Assert.Equal("That order is cancelled.", cancelled.Message);

        _store.Save("C002", 21000, One, "2026-12-01");
        Assert.Equal(DispatchResult.Dispatched, Dispatch(2, "2026-12-01").Result);
        var twice = Dispatch(2, "2026-12-05");
        Assert.Equal(DispatchResult.AlreadyDispatched, twice.Result);
        Assert.Equal("That order is dispatched.", twice.Message);
        Assert.Equal("2026-12-01", _store.Load(2)!.DispatchDate);

        _store.Save("C002", 21000, One, "2026-12-01");
        var early = Dispatch(3, "2026-11-30");
        Assert.Equal(DispatchResult.BeforeOrderDate, early.Result);
        Assert.Equal("The dispatch date is before the order date.", early.Message);
        Assert.Null(_store.Load(3)!.DispatchDate);
    }

    [Fact]
    public void NotEnoughStockNamesTheFirstShortProductAndStoresNothing()
    {
        _store.Save("C002", 54900, [new("P001", 61)], "2026-12-01");
        var single = Dispatch(1, "2026-12-01");
        Assert.Equal(DispatchResult.NotEnoughStock, single.Result);
        Assert.Equal("Not enough stock to dispatch order 1: P001 (61 ordered, 60 on hand).", single.Message);

        // Split lines are summed; the first short product in product id order is named, whatever the line order.
        _store.Save("C002", 54900, [new("P001", 30), new("P003", 10000), new("P001", 31)], "2026-12-01");
        var split = Dispatch(2, "2026-12-01");
        Assert.Equal("Not enough stock to dispatch order 2: P001 (61 ordered, 60 on hand).", split.Message);
        _store.Save("C002", 100, [new("P003", 10000), new("P001", 1)], "2026-12-01");
        Assert.Equal("Not enough stock to dispatch order 3: P003 (10000 ordered, 9999 on hand).", Dispatch(3, "2026-12-01").Message);

        Assert.All(new long[] { 1, 2, 3 }, id => Assert.Null(_store.Load(id)!.DispatchDate));
        Assert.Empty(_store.ReadOpenOrders("C002", null).DispatchedInvoices);
    }

    [Fact]
    public void AProductNoLongerInTheCatalogueHasNothingOnHand()
    {
        _store.Save("C002", 100, [new("P999", 1)], "2026-12-01");
        var result = Dispatch(1, "2026-12-01");
        Assert.Equal(DispatchResult.NotEnoughStock, result.Result);
        Assert.Equal("Not enough stock to dispatch order 1: P999 (1 ordered, 0 on hand).", result.Message);
    }

    [Fact]
    public void OpenOrdersDoNotBlockADispatch()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Save("C002", 43050, [new("P001", 41)], "2026-12-01");
        Assert.Equal(DispatchResult.Dispatched, Dispatch(1, "2026-12-01").Result);
        var second = Dispatch(2, "2026-12-01");
        Assert.Equal(DispatchResult.NotEnoughStock, second.Result);
        Assert.Equal("Not enough stock to dispatch order 2: P001 (41 ordered, 40 on hand).", second.Message);
    }

    [Fact]
    public void DispatchedOrderIsFinal()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        Dispatch(1, "2026-12-01");
        Assert.Equal(CancelResult.Dispatched, _store.Cancel(1, out var order));
        Assert.Equal("2026-12-01", order!.DispatchDate);
        Assert.False(_store.Load(1)!.Cancelled);
    }

    [Fact]
    public void ReadAndListShowTheDispatchDate()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Save("C002", 9995, [new("P003", 5)], "2026-12-01");
        Dispatch(1, "2026-12-02");
        var listed = _store.ListOrders("C002");
        Assert.Equal([2, 1], listed.Select(o => o.OrderId));
        Assert.Null(listed[0].DispatchDate);
        Assert.Equal("2026-12-02", listed[1].DispatchDate);
        Assert.Null(_store.Load(2)!.DispatchDate);
    }

    [Fact]
    public void ResetDeletesTheDispatches()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        Dispatch(1, "2026-12-01");
        _store.Reset();
        Assert.Empty(_store.ReadOpenOrders("C002", null).DispatchedInvoices);
        Assert.Empty(_store.ReadOpenOrders("C002", null).DispatchedQuantities);
        // Numbering restarts, and the new order 1 is open.
        Assert.Equal(1, _store.Save("C002", 21000, One, "2026-12-01"));
        Assert.Null(_store.Load(1)!.DispatchDate);
    }

    [Fact]
    public void UndatedOrderDispatchesOnAnyDateAndAnOlderFileGainsTheTable()
    {
        var path = Path.Combine(Path.GetTempPath(), $"wod-store-{Guid.NewGuid():N}.db");
        try
        {
            using (var connection = new SqliteConnection($"Data Source={path};Pooling=False"))
            {
                connection.Open();
                using var command = connection.CreateCommand();
                command.CommandText =
                    "CREATE TABLE orders (order_id INTEGER PRIMARY KEY, customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL);" +
                    "CREATE TABLE order_lines (order_id INTEGER NOT NULL REFERENCES orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no));" +
                    "CREATE TABLE cancelled_orders (order_id INTEGER PRIMARY KEY REFERENCES orders(order_id));" +
                    "INSERT INTO orders VALUES (1, 'C002', 21000);" +
                    "INSERT INTO order_lines VALUES (1, 1, 'P001', 20);";
                command.ExecuteNonQuery();
            }
            new OrderStore(path).EnsureCreated();
            var store = new OrderStore(path);
            store.EnsureCreated();
            Assert.Null(store.Load(1)!.OrderDate);
            Assert.Equal(DispatchResult.Dispatched, Dispatch(store, 1, "2020-01-01").Result);
            Assert.Equal("2020-01-01", store.Load(1)!.DispatchDate);
        }
        finally
        {
            foreach (var file in new[] { path, path + "-journal" })
                if (File.Exists(file)) File.Delete(file);
        }
    }

    [Fact]
    public void SecondStoreSeesTheFirstDispatch()
    {
        _store.Save("C002", 42000, [new("P001", 40)], "2026-12-01");
        _store.Save("C002", 31500, [new("P001", 30)], "2026-12-01");
        var second = new OrderStore(_path);
        Assert.Equal(DispatchResult.Dispatched, Dispatch(_store, 1, "2026-12-01").Result);
        var refused = Dispatch(second, 2, "2026-12-01");
        Assert.Equal(DispatchResult.NotEnoughStock, refused.Result);
        Assert.Equal("Not enough stock to dispatch order 2: P001 (30 ordered, 20 on hand).", refused.Message);
    }

    private static void AssertStored(StoredOrder? order, long id, long total, bool cancelled,
        IReadOnlyList<StoredLine> lines)
    {
        Assert.NotNull(order);
        Assert.Equal(id, order.OrderId);
        Assert.Equal("C002", order.CustomerId);
        Assert.Equal(total, order.OrderTotalCents);
        Assert.Equal(cancelled, order.Cancelled);
        Assert.Equal(lines, order.Lines);
    }

    [Fact]
    public void SaveStoresTheAsOfDate()
    {
        _store.Save("C002", 21000, One, "2026-12-03");
        Assert.Equal("2026-12-03", _store.ListOrders("C002")[0].OrderDate);
    }

    [Fact]
    public void ListIsNewestDateFirstThenHigherNumber()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Save("C002", 19990, [new("P003", 10)], "2026-12-03");
        _store.Save("C002", 15750, [new("P001", 15)], "2026-12-02");
        _store.Save("C002", 9995, [new("P003", 5)], "2026-12-02");
        Assert.Equal(CancelResult.Cancelled, _store.Cancel(3, out _));
        var list = _store.ListOrders("C002");
        Assert.Equal([2L, 4L, 3L, 1L], list.Select(o => o.OrderId));
        Assert.Equal([false, false, true, false], list.Select(o => o.Cancelled));
    }

    [Fact]
    public void ListHoldsOnlyThatCustomersOrders()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Save("C004", 42000, [new("P001", 40)], "2026-12-01");
        Assert.Equal([1L], _store.ListOrders("C002").Select(o => o.OrderId));
        Assert.Equal([2L], _store.ListOrders("C004").Select(o => o.OrderId));
        Assert.Empty(_store.ListOrders("C003"));
    }

    [Fact]
    public void ListMatchesTheSavedOrderRead()
    {
        _store.Save("C002", 21000, One, "2026-12-01");
        _store.Save("C002", 30995, [new("P001", 12), new("P001", 8), new("P003", 5)], "2026-12-02");
        _store.Cancel(1, out _);
        var list = _store.ListOrders("C002");
        Assert.Equal(2, list.Count);
        foreach (var listed in list)
        {
            var read = _store.Load(listed.OrderId)!;
            Assert.Equal(read.OrderTotalCents, listed.OrderTotalCents);
            Assert.Equal(read.Cancelled, listed.Cancelled);
            Assert.Equal(read.Lines, listed.Lines);
        }
    }

    [Fact]
    public void AmendmentKeepsTheOrderDate()
    {
        var id = _store.Save("C002", 21000, One, "2026-12-01");
        _store.Replace(id, 9995, [new("P003", 5)]);
        var listed = _store.ListOrders("C002").Single();
        Assert.Equal("2026-12-01", listed.OrderDate);
        Assert.Equal(9995, listed.OrderTotalCents);
        Assert.Equal([new StoredLine("P003", 5)], listed.Lines);
    }

    private static void CreateReleaseNineFile(string path)
    {
        using var connection = new SqliteConnection($"Data Source={path};Pooling=False");
        connection.Open();
        using var command = connection.CreateCommand();
        command.CommandText =
            "CREATE TABLE orders (order_id INTEGER PRIMARY KEY, customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL);" +
            "CREATE TABLE order_lines (order_id INTEGER NOT NULL REFERENCES orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no));" +
            "CREATE TABLE cancelled_orders (order_id INTEGER PRIMARY KEY REFERENCES orders(order_id));" +
            "INSERT INTO orders VALUES (1, 'C002', 21000); INSERT INTO order_lines VALUES (1, 1, 'P001', 20);";
        command.ExecuteNonQuery();
    }

    [Fact]
    public void OlderFileGainsTheColumnAndListsUndatedOrdersLast()
    {
        var path = Path.Combine(Path.GetTempPath(), $"wod-older-{Guid.NewGuid():N}.db");
        try
        {
            CreateReleaseNineFile(path);
            new OrderStore(path).EnsureCreated();
            var store = new OrderStore(path);
            store.EnsureCreated();
            Assert.Equal(2, store.Save("C002", 9995, [new("P003", 5)], "2026-12-01"));
            var list = store.ListOrders("C002");
            Assert.Equal([2L, 1L], list.Select(o => o.OrderId));
            Assert.Equal(["2026-12-01", null], list.Select(o => o.OrderDate));
            Assert.Equal([new StoredLine("P001", 20)], list[1].Lines);
        }
        finally
        {
            DeleteFiles(path);
        }
    }

    [Fact]
    public void ColumnAddedByAnotherProgramDuringOpenIsNotAddedTwice()
    {
        var path = Path.Combine(Path.GetTempPath(), $"wod-race-{Guid.NewGuid():N}.db");
        try
        {
            CreateReleaseNineFile(path);
            using var held = new ManualResetEventSlim();
            var other = Task.Run(() =>
            {
                using var connection = new SqliteConnection($"Data Source={path};Pooling=False");
                connection.Open();
                using var begin = connection.CreateCommand();
                begin.CommandText = "BEGIN IMMEDIATE";
                begin.ExecuteNonQuery();
                held.Set();
                Thread.Sleep(500);
                using var alter = connection.CreateCommand();
                alter.CommandText = "ALTER TABLE orders ADD COLUMN order_date TEXT";
                alter.ExecuteNonQuery();
                using var commit = connection.CreateCommand();
                commit.CommandText = "COMMIT";
                commit.ExecuteNonQuery();
            });
            Exception? failure = null;
            try
            {
                Assert.True(held.Wait(TimeSpan.FromSeconds(10)));
                new OrderStore(path).EnsureCreated();
            }
            catch (Exception e)
            {
                failure = e;
            }
            other.GetAwaiter().GetResult();
            Assert.Null(failure);
            Assert.Equal(1L, new OrderStore(path).ListOrders("C002").Single().OrderId);
        }
        finally
        {
            DeleteFiles(path);
        }
    }

    private static void DeleteFiles(string path)
    {
        foreach (var file in new[] { path, path + "-journal", path + "-wal", path + "-shm" })
            if (File.Exists(file)) File.Delete(file);
    }

    [Theory]
    [InlineData("1", 1)]
    [InlineData("001", 1)]
    [InlineData("00000001", 1)]
    [InlineData("000000001", 1)]
    [InlineData("999999999", 999999999)]
    public void ParsesValidOrderNumbers(string text, long expected)
    {
        Assert.True(OrderStore.TryParseOrderId(text, out var id));
        Assert.Equal(expected, id);
    }

    [Theory]
    [InlineData("")]
    [InlineData("0")]
    [InlineData("000000000")]
    [InlineData("0000000001")]
    [InlineData("1234567890")]
    [InlineData("+1")]
    [InlineData("-1")]
    [InlineData(" 1")]
    [InlineData("1 ")]
    [InlineData("1.0")]
    [InlineData("abc")]
    [InlineData("\uFF11")]
    [InlineData("\u0661")]
    public void RejectsInvalidOrderNumbers(string text) =>
        Assert.False(OrderStore.TryParseOrderId(text, out _));
}
