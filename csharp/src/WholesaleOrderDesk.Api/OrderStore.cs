using System.Globalization;
using System.Text.Json.Serialization;
using Microsoft.Data.Sqlite;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Api;

public sealed record StoredLine(string ProductId, int Quantity);

/// <summary>
/// A stored order as the read body shows it. <paramref name="DispatchDate"/> is YYYY-MM-DD once dispatched, else null;
/// <paramref name="OrderDate"/> (null for an order from an older file) is kept out of the body.
/// </summary>
public sealed record StoredOrder(long OrderId, string CustomerId, long OrderTotalCents, bool Cancelled,
    string? DispatchDate, IReadOnlyList<StoredLine> Lines, [property: JsonIgnore] string? OrderDate = null);

/// <summary>One row of a customer's order list; <paramref name="OrderDate"/> is null for an order from an older file.</summary>
public sealed record ListedOrder(long OrderId, string? OrderDate, bool Cancelled, string? DispatchDate,
    long OrderTotalCents, IReadOnlyList<StoredLine> Lines);

public enum CancelResult { Cancelled, NotFound, AlreadyCancelled, Dispatched }

public enum DispatchResult { Dispatched, NotFound, Cancelled, AlreadyDispatched, BeforeOrderDate, NotEnoughStock }

/// <summary>
/// Saved orders in a SQLite file. Every operation opens its own connection (pooling off, so the file is
/// released at once); writes run in one immediate transaction, and reads in one deferred transaction so they
/// see a single state of the file.
/// </summary>
public sealed class OrderStore(string path)
{
    private readonly string _connectionString = new SqliteConnectionStringBuilder
    {
        DataSource = path,
        Mode = SqliteOpenMode.ReadWriteCreate,
        Pooling = false,
    }.ToString();

    public void EnsureCreated()
    {
        using var connection = Open();
        Run(connection, null,
            "CREATE TABLE IF NOT EXISTS orders (order_id INTEGER PRIMARY KEY, customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL)");
        Run(connection, null,
            "CREATE TABLE IF NOT EXISTS order_lines (order_id INTEGER NOT NULL REFERENCES orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no))");
        Run(connection, null,
            "CREATE TABLE IF NOT EXISTS cancelled_orders (order_id INTEGER PRIMARY KEY REFERENCES orders(order_id))");
        Run(connection, null,
            "CREATE TABLE IF NOT EXISTS dispatched_orders (order_id INTEGER PRIMARY KEY REFERENCES orders(order_id), dispatch_date TEXT NOT NULL)");
        // A file from before the order date has no order_date. The check is repeated inside the write transaction
        // (which holds the write lock), so two programs opening one older file add the column once.
        if (HasOrderDateColumn(connection, null)) return;
        using var tx = connection.BeginTransaction(deferred: false);
        if (!HasOrderDateColumn(connection, tx)) Run(connection, tx, "ALTER TABLE orders ADD COLUMN order_date TEXT");
        tx.Commit();
    }

    private static bool HasOrderDateColumn(SqliteConnection connection, SqliteTransaction? tx)
    {
        using var command = Command(connection, tx, "PRAGMA table_info(orders)");
        using var reader = command.ExecuteReader();
        var name = reader.GetOrdinal("name");
        while (reader.Read())
            if (string.Equals(reader.GetString(name), "order_date", StringComparison.Ordinal)) return true;
        return false;
    }

    /// <summary>
    /// Runs <paramref name="work"/> inside one <c>BEGIN IMMEDIATE</c> transaction and commits when it returns, so
    /// a second writer waits and then sees the first one's changes. If it throws, nothing is written.
    /// </summary>
    public T InWriteTransaction<T>(Func<OrderTransaction, T> work) => InTransaction(deferred: false, work);

    /// <summary>Runs <paramref name="work"/> inside one deferred transaction (as <see cref="Load"/>): it takes no write lock.</summary>
    public T InReadTransaction<T>(Func<OrderTransaction, T> work) => InTransaction(deferred: true, work);

    public long Save(string customerId, long orderTotalCents, IReadOnlyList<StoredLine> lines, string orderDate) =>
        InWriteTransaction(tx => tx.Save(customerId, orderTotalCents, lines, orderDate));

    /// <summary>Every order of <paramref name="customerId"/>, cancelled ones included, newest date first (see <see cref="OrderTransaction.ListOrders"/>).</summary>
    public IReadOnlyList<ListedOrder> ListOrders(string customerId) =>
        InReadTransaction(tx => tx.ListOrders(customerId));

    public StoredOrder? Load(long orderId) => InTransaction(deferred: true, tx => tx.Load(orderId));

    /// <summary>The open orders a check of <paramref name="customerId"/> counts, leaving out the order being amended.</summary>
    public OpenOrders ReadOpenOrders(string customerId, long? excludeOrderId) =>
        InTransaction(deferred: true, tx => tx.ReadOpenOrders(customerId, excludeOrderId));

    public void Replace(long orderId, long orderTotalCents, IReadOnlyList<StoredLine> lines) =>
        InWriteTransaction(tx =>
        {
            tx.Replace(orderId, orderTotalCents, lines);
            return true;
        });

    /// <summary>Cancels a stored, open order in one transaction; <paramref name="order"/> is the order as now stored.</summary>
    public CancelResult Cancel(long orderId, out StoredOrder? order)
    {
        StoredOrder? found = null;
        var result = InWriteTransaction(tx => tx.Cancel(orderId, out found));
        order = found;
        return result;
    }

    public void Reset() =>
        InWriteTransaction(tx =>
        {
            tx.DeleteAll();
            return true;
        });

    /// <summary>1 to 9 ASCII digits with a value above 0; anything else is not an order number.</summary>
    public static bool TryParseOrderId(string text, out long orderId)
    {
        orderId = 0;
        if (text.Length is < 1 or > 9) return false;
        long value = 0;
        foreach (var c in text)
        {
            if (c is < '0' or > '9') return false;
            value = value * 10 + (c - '0');
        }
        if (value <= 0) return false;
        orderId = value;
        return true;
    }

    private T InTransaction<T>(bool deferred, Func<OrderTransaction, T> work)
    {
        using var connection = Open();
        using var tx = connection.BeginTransaction(deferred);
        var result = work(new OrderTransaction(connection, tx));
        tx.Commit();
        return result;
    }

    private SqliteConnection Open()
    {
        var connection = new SqliteConnection(_connectionString);
        connection.Open();
        return connection;
    }

    internal static SqliteCommand Command(SqliteConnection connection, SqliteTransaction? tx, string sql,
        params (string Name, object Value)[] parameters)
    {
        var command = connection.CreateCommand();
        command.Transaction = tx;
        command.CommandText = sql;
        foreach (var (name, value) in parameters) command.Parameters.AddWithValue(name, value);
        return command;
    }

    internal static void Run(SqliteConnection connection, SqliteTransaction? tx, string sql,
        params (string Name, object Value)[] parameters)
    {
        using var command = Command(connection, tx, sql, parameters);
        command.ExecuteNonQuery();
    }
}

/// <summary>The store's operations inside one open transaction (see <see cref="OrderStore.InWriteTransaction"/>).</summary>
public sealed class OrderTransaction
{
    private const string OpenOrderIds =
        "order_id <> $exclude AND order_id NOT IN (SELECT order_id FROM cancelled_orders)" +
        " AND order_id NOT IN (SELECT order_id FROM dispatched_orders)";

    /// <summary>Payment terms: a dispatched order is due this many days after its dispatch date.</summary>
    private const int DispatchTermsDays = 30;

    private readonly SqliteConnection _connection;
    private readonly SqliteTransaction _tx;

    internal OrderTransaction(SqliteConnection connection, SqliteTransaction tx)
    {
        _connection = connection;
        _tx = tx;
    }

    public StoredOrder? Load(long orderId)
    {
        string customerId;
        long total;
        bool cancelled;
        string? orderDate, dispatchDate;
        using (var head = Command(
            "SELECT o.customer_id, o.order_total_cents, c.order_id IS NOT NULL, o.order_date, d.dispatch_date FROM orders o " +
            "LEFT JOIN cancelled_orders c ON c.order_id = o.order_id " +
            "LEFT JOIN dispatched_orders d ON d.order_id = o.order_id WHERE o.order_id = $id", ("$id", orderId)))
        using (var reader = head.ExecuteReader())
        {
            if (!reader.Read()) return null;
            customerId = reader.GetString(0);
            total = reader.GetInt64(1);
            cancelled = reader.GetInt64(2) != 0;
            orderDate = reader.IsDBNull(3) ? null : reader.GetString(3);
            dispatchDate = reader.IsDBNull(4) ? null : reader.GetString(4);
        }
        var lines = new List<StoredLine>();
        using (var body = Command(
            "SELECT product_id, quantity FROM order_lines WHERE order_id = $id ORDER BY line_no", ("$id", orderId)))
        using (var reader = body.ExecuteReader())
        {
            while (reader.Read()) lines.Add(new StoredLine(reader.GetString(0), checked((int)reader.GetInt64(1))));
        }
        return new StoredOrder(orderId, customerId, total, cancelled, dispatchDate, lines, orderDate);
    }

    /// <summary>
    /// The customer's open order totals, and every customer's open quantities per product, leaving out
    /// <paramref name="excludeOrderId"/> (order ids are above 0, so null excludes nothing); and the customer's
    /// dispatched orders as invoices and every customer's dispatched quantities, which the exclusion never touches
    /// (a dispatched order is never the one being amended).
    /// </summary>
    public OpenOrders ReadOpenOrders(string customerId, long? excludeOrderId)
    {
        var exclude = ("$exclude", (object)(excludeOrderId ?? 0));
        long credit;
        using (var sum = Command(
            $"SELECT COALESCE(SUM(order_total_cents), 0) FROM orders WHERE customer_id = $customer AND {OpenOrderIds}",
            ("$customer", customerId), exclude))
            credit = (long)sum.ExecuteScalar()!;
        var quantities = new Dictionary<string, int>();
        using (var held = Command(
            $"SELECT product_id, SUM(quantity) FROM order_lines WHERE {OpenOrderIds} GROUP BY product_id", exclude))
        using (var reader = held.ExecuteReader())
        {
            while (reader.Read()) quantities[reader.GetString(0)] = checked((int)reader.GetInt64(1));
        }
        var invoices = new List<Invoice>();
        using (var dispatched = Command(
            "SELECT o.order_id, o.order_total_cents, d.dispatch_date FROM orders o " +
            "JOIN dispatched_orders d ON d.order_id = o.order_id WHERE o.customer_id = $customer ORDER BY o.order_id",
            ("$customer", customerId)))
        using (var reader = dispatched.ExecuteReader())
        {
            while (reader.Read())
            {
                var id = reader.GetInt64(0);
                if (!AsOfDate.TryParse(reader.GetString(2), out var dispatchDate))
                    throw new InvalidCastException($"Order {id} has an invalid dispatch date.");
                invoices.Add(new Invoice($"ORD-{id.ToString(CultureInfo.InvariantCulture)}", reader.GetInt64(1),
                    InvoiceStatus.Open, dispatchDate.AddDays(DispatchTermsDays)));
            }
        }
        return new OpenOrders(credit, quantities)
        {
            DispatchedInvoices = invoices,
            DispatchedQuantities = ReadDispatchedQuantities(),
        };
    }

    /// <summary>Every customer's dispatched quantity per product.</summary>
    private Dictionary<string, int> ReadDispatchedQuantities()
    {
        var quantities = new Dictionary<string, int>();
        using var gone = Command(
            "SELECT l.product_id, SUM(l.quantity) FROM order_lines l " +
            "JOIN dispatched_orders d ON d.order_id = l.order_id GROUP BY l.product_id");
        using var reader = gone.ExecuteReader();
        while (reader.Read()) quantities[reader.GetString(0)] = checked((int)reader.GetInt64(1));
        return quantities;
    }

    /// <summary>
    /// The customer's orders, cancelled ones included, in one query: dated orders first, newest date first, then the
    /// higher number; undated orders (from an older file) last, higher number first. Lines are in line order.
    /// </summary>
    public IReadOnlyList<ListedOrder> ListOrders(string customerId)
    {
        var orders = new List<ListedOrder>();
        var lines = new List<StoredLine>();
        using var query = Command(
            "SELECT o.order_id, o.order_date, o.order_total_cents, c.order_id IS NOT NULL, l.product_id, l.quantity, d.dispatch_date " +
            "FROM orders o LEFT JOIN order_lines l ON l.order_id = o.order_id " +
            "LEFT JOIN cancelled_orders c ON c.order_id = o.order_id " +
            "LEFT JOIN dispatched_orders d ON d.order_id = o.order_id WHERE o.customer_id = $customer" +
            " ORDER BY o.order_date IS NULL, o.order_date DESC, o.order_id DESC, l.line_no",
            ("$customer", customerId));
        using var reader = query.ExecuteReader();
        long? current = null;
        string? date = null, dispatchDate = null;
        long total = 0;
        var cancelled = false;
        void Finish()
        {
            if (current is { } id) orders.Add(new ListedOrder(id, date, cancelled, dispatchDate, total, lines.ToList()));
            lines.Clear();
        }
        while (reader.Read())
        {
            var id = reader.GetInt64(0);
            if (id != current)
            {
                Finish();
                current = id;
                date = reader.IsDBNull(1) ? null : reader.GetString(1);
                total = reader.GetInt64(2);
                cancelled = reader.GetInt64(3) != 0;
                dispatchDate = reader.IsDBNull(6) ? null : reader.GetString(6);
            }
            if (!reader.IsDBNull(4)) lines.Add(new StoredLine(reader.GetString(4), checked((int)reader.GetInt64(5))));
        }
        Finish();
        return orders;
    }

    public long Save(string customerId, long orderTotalCents, IReadOnlyList<StoredLine> lines, string orderDate)
    {
        long orderId;
        using (var next = Command("SELECT COALESCE(MAX(order_id), 0) + 1 FROM orders"))
            orderId = (long)next.ExecuteScalar()!;
        Run("INSERT INTO orders (order_id, customer_id, order_total_cents, order_date) VALUES ($id, $customer, $total, $date)",
            ("$id", orderId), ("$customer", customerId), ("$total", orderTotalCents), ("$date", orderDate));
        InsertLines(orderId, lines);
        return orderId;
    }

    public void Replace(long orderId, long orderTotalCents, IReadOnlyList<StoredLine> lines)
    {
        Run("DELETE FROM order_lines WHERE order_id = $id", ("$id", orderId));
        InsertLines(orderId, lines);
        Run("UPDATE orders SET order_total_cents = $total WHERE order_id = $id",
            ("$total", orderTotalCents), ("$id", orderId));
    }

    internal CancelResult Cancel(long orderId, out StoredOrder? order)
    {
        order = Load(orderId);
        if (order is null) return CancelResult.NotFound;
        if (order.Cancelled) return CancelResult.AlreadyCancelled;
        if (order.DispatchDate is not null) return CancelResult.Dispatched;
        Run("INSERT INTO cancelled_orders (order_id) VALUES ($id)", ("$id", orderId));
        order = order with { Cancelled = true };
        return CancelResult.Cancelled;
    }

    /// <summary>
    /// Dispatches a stored, open order on <paramref name="dispatchDate"/> when the warehouse covers it, in the order of
    /// the release 11 rules; <paramref name="order"/> is the order as now stored (null for <see cref="DispatchResult.NotFound"/>)
    /// and <paramref name="message"/> the refusal's error message. Nothing is written for a refusal.
    /// </summary>
    public DispatchResult Dispatch(long orderId, DateOnly dispatchDate, IReadOnlyList<Product> products,
        out StoredOrder? order, out string message)
    {
        message = "";
        order = Load(orderId);
        if (order is null)
        {
            message = "No saved order with that number.";
            return DispatchResult.NotFound;
        }
        if (order.Cancelled)
        {
            message = "That order is cancelled.";
            return DispatchResult.Cancelled;
        }
        if (order.DispatchDate is not null)
        {
            message = "That order is dispatched.";
            return DispatchResult.AlreadyDispatched;
        }
        var text = dispatchDate.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        // Both dates are YYYY-MM-DD with a four-digit year, so text order is date order.
        if (order.OrderDate is not null && string.CompareOrdinal(text, order.OrderDate) < 0)
        {
            message = "The dispatch date is before the order date.";
            return DispatchResult.BeforeOrderDate;
        }
        // On hand is the catalogue less what has been dispatched, never below 0; a product no longer in the catalogue has none.
        var dispatched = ReadDispatchedQuantities();
        foreach (var productId in order.Lines.Select(l => l.ProductId).Distinct().Order(StringComparer.Ordinal))
        {
            var ordered = order.Lines.Where(l => l.ProductId == productId).Sum(l => l.Quantity);
            var onHand = Math.Max(0,
                (products.FirstOrDefault(p => p.Id == productId)?.AvailableQuantity ?? 0) - dispatched.GetValueOrDefault(productId));
            if (ordered <= onHand) continue;
            message = $"Not enough stock to dispatch order {orderId}: {productId} ({ordered} ordered, {onHand} on hand).";
            return DispatchResult.NotEnoughStock;
        }
        Run("INSERT INTO dispatched_orders (order_id, dispatch_date) VALUES ($id, $date)", ("$id", orderId), ("$date", text));
        order = order with { DispatchDate = text };
        return DispatchResult.Dispatched;
    }

    internal void DeleteAll()
    {
        Run("DELETE FROM dispatched_orders");
        Run("DELETE FROM cancelled_orders");
        Run("DELETE FROM order_lines");
        Run("DELETE FROM orders");
    }

    private void InsertLines(long orderId, IReadOnlyList<StoredLine> lines)
    {
        for (var i = 0; i < lines.Count; i++)
            Run("INSERT INTO order_lines (order_id, line_no, product_id, quantity) VALUES ($id, $no, $product, $quantity)",
                ("$id", orderId), ("$no", (long)i + 1), ("$product", lines[i].ProductId), ("$quantity", (long)lines[i].Quantity));
    }

    private SqliteCommand Command(string sql, params (string Name, object Value)[] parameters) =>
        OrderStore.Command(_connection, _tx, sql, parameters);

    private void Run(string sql, params (string Name, object Value)[] parameters) =>
        OrderStore.Run(_connection, _tx, sql, parameters);
}
