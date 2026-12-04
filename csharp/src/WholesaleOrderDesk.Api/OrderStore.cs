using Microsoft.Data.Sqlite;
using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Api;

public sealed record StoredLine(string ProductId, int Quantity);

public sealed record StoredOrder(long OrderId, string CustomerId, long OrderTotalCents, bool Cancelled,
    IReadOnlyList<StoredLine> Lines);

public enum CancelResult { Cancelled, NotFound, AlreadyCancelled }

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
    }

    /// <summary>
    /// Runs <paramref name="work"/> inside one <c>BEGIN IMMEDIATE</c> transaction and commits when it returns, so
    /// a second writer waits and then sees the first one's changes. If it throws, nothing is written.
    /// </summary>
    public T InWriteTransaction<T>(Func<OrderTransaction, T> work) => InTransaction(deferred: false, work);

    /// <summary>Runs <paramref name="work"/> inside one deferred transaction (as <see cref="Load"/>): it takes no write lock.</summary>
    public T InReadTransaction<T>(Func<OrderTransaction, T> work) => InTransaction(deferred: true, work);

    public long Save(string customerId, long orderTotalCents, IReadOnlyList<StoredLine> lines) =>
        InWriteTransaction(tx => tx.Save(customerId, orderTotalCents, lines));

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
        "order_id <> $exclude AND order_id NOT IN (SELECT order_id FROM cancelled_orders)";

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
        using (var head = Command(
            "SELECT o.customer_id, o.order_total_cents, c.order_id IS NOT NULL FROM orders o " +
            "LEFT JOIN cancelled_orders c ON c.order_id = o.order_id WHERE o.order_id = $id", ("$id", orderId)))
        using (var reader = head.ExecuteReader())
        {
            if (!reader.Read()) return null;
            customerId = reader.GetString(0);
            total = reader.GetInt64(1);
            cancelled = reader.GetInt64(2) != 0;
        }
        var lines = new List<StoredLine>();
        using (var body = Command(
            "SELECT product_id, quantity FROM order_lines WHERE order_id = $id ORDER BY line_no", ("$id", orderId)))
        using (var reader = body.ExecuteReader())
        {
            while (reader.Read()) lines.Add(new StoredLine(reader.GetString(0), checked((int)reader.GetInt64(1))));
        }
        return new StoredOrder(orderId, customerId, total, cancelled, lines);
    }

    /// <summary>
    /// The customer's open order totals, and every customer's open quantities per product, leaving out
    /// <paramref name="excludeOrderId"/> (order ids are above 0, so null excludes nothing).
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
        return new OpenOrders(credit, quantities);
    }

    public long Save(string customerId, long orderTotalCents, IReadOnlyList<StoredLine> lines)
    {
        long orderId;
        using (var next = Command("SELECT COALESCE(MAX(order_id), 0) + 1 FROM orders"))
            orderId = (long)next.ExecuteScalar()!;
        Run("INSERT INTO orders (order_id, customer_id, order_total_cents) VALUES ($id, $customer, $total)",
            ("$id", orderId), ("$customer", customerId), ("$total", orderTotalCents));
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
        Run("INSERT INTO cancelled_orders (order_id) VALUES ($id)", ("$id", orderId));
        order = order with { Cancelled = true };
        return CancelResult.Cancelled;
    }

    internal void DeleteAll()
    {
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
