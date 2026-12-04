using Microsoft.Data.Sqlite;

namespace WholesaleOrderDesk.Api;

public sealed record StoredLine(string ProductId, int Quantity);

public sealed record StoredOrder(long OrderId, string CustomerId, long OrderTotalCents, IReadOnlyList<StoredLine> Lines);

/// <summary>
/// Saved orders in a SQLite file. Every operation opens its own connection (pooling off, so the file is
/// released at once) and writes run in one immediate transaction.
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
    }

    public long Save(string customerId, long orderTotalCents, IReadOnlyList<StoredLine> lines)
    {
        using var connection = Open();
        using var tx = connection.BeginTransaction(deferred: false);
        long orderId;
        using (var next = Command(connection, tx, "SELECT COALESCE(MAX(order_id), 0) + 1 FROM orders"))
            orderId = (long)next.ExecuteScalar()!;
        Run(connection, tx, "INSERT INTO orders (order_id, customer_id, order_total_cents) VALUES ($id, $customer, $total)",
            ("$id", orderId), ("$customer", customerId), ("$total", orderTotalCents));
        InsertLines(connection, tx, orderId, lines);
        tx.Commit();
        return orderId;
    }

    public StoredOrder? Load(long orderId)
    {
        using var connection = Open();
        string customerId;
        long total;
        using (var head = Command(connection, null,
            "SELECT customer_id, order_total_cents FROM orders WHERE order_id = $id", ("$id", orderId)))
        using (var reader = head.ExecuteReader())
        {
            if (!reader.Read()) return null;
            customerId = reader.GetString(0);
            total = reader.GetInt64(1);
        }
        var lines = new List<StoredLine>();
        using (var body = Command(connection, null,
            "SELECT product_id, quantity FROM order_lines WHERE order_id = $id ORDER BY line_no", ("$id", orderId)))
        using (var reader = body.ExecuteReader())
        {
            while (reader.Read()) lines.Add(new StoredLine(reader.GetString(0), checked((int)reader.GetInt64(1))));
        }
        return new StoredOrder(orderId, customerId, total, lines);
    }

    public void Replace(long orderId, long orderTotalCents, IReadOnlyList<StoredLine> lines)
    {
        using var connection = Open();
        using var tx = connection.BeginTransaction(deferred: false);
        Run(connection, tx, "DELETE FROM order_lines WHERE order_id = $id", ("$id", orderId));
        InsertLines(connection, tx, orderId, lines);
        Run(connection, tx, "UPDATE orders SET order_total_cents = $total WHERE order_id = $id",
            ("$total", orderTotalCents), ("$id", orderId));
        tx.Commit();
    }

    public void Reset()
    {
        using var connection = Open();
        using var tx = connection.BeginTransaction(deferred: false);
        Run(connection, tx, "DELETE FROM order_lines");
        Run(connection, tx, "DELETE FROM orders");
        tx.Commit();
    }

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

    private SqliteConnection Open()
    {
        var connection = new SqliteConnection(_connectionString);
        connection.Open();
        return connection;
    }

    private static void InsertLines(SqliteConnection connection, SqliteTransaction tx, long orderId,
        IReadOnlyList<StoredLine> lines)
    {
        for (var i = 0; i < lines.Count; i++)
            Run(connection, tx,
                "INSERT INTO order_lines (order_id, line_no, product_id, quantity) VALUES ($id, $no, $product, $quantity)",
                ("$id", orderId), ("$no", (long)i + 1), ("$product", lines[i].ProductId), ("$quantity", (long)lines[i].Quantity));
    }

    private static SqliteCommand Command(SqliteConnection connection, SqliteTransaction? tx, string sql,
        params (string Name, object Value)[] parameters)
    {
        var command = connection.CreateCommand();
        command.Transaction = tx;
        command.CommandText = sql;
        foreach (var (name, value) in parameters) command.Parameters.AddWithValue(name, value);
        return command;
    }

    private static void Run(SqliteConnection connection, SqliteTransaction? tx, string sql,
        params (string Name, object Value)[] parameters)
    {
        using var command = Command(connection, tx, sql, parameters);
        command.ExecuteNonQuery();
    }
}
