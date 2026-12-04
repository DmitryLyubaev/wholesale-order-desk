using WholesaleOrderDesk.Api;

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
        Assert.Equal(1, _store.Save("C002", 21000, One));
        Assert.Equal(2, _store.Save("C002", 21000, One));
    }

    [Fact]
    public void ResetRestartsNumbering()
    {
        _store.Save("C002", 21000, One);
        _store.Save("C002", 21000, One);
        _store.Reset();
        Assert.Null(_store.Load(1));
        Assert.Equal(1, _store.Save("C002", 21000, One));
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
        var id = _store.Save("C002", 30995, lines);
        var order = _store.Load(id)!;
        Assert.Equal(id, order.OrderId);
        Assert.Equal("C002", order.CustomerId);
        Assert.Equal(30995, order.OrderTotalCents);
        Assert.Equal(lines, order.Lines);
    }

    [Fact]
    public void ReplaceChangesLinesAndTotalOnly()
    {
        var id = _store.Save("C002", 31500, [new("P001", 30), new("P003", 1)]);
        _store.Replace(id, 21000, One);
        var order = _store.Load(id)!;
        Assert.Equal("C002", order.CustomerId);
        Assert.Equal(21000, order.OrderTotalCents);
        Assert.Equal(One, order.Lines);
    }

    [Fact]
    public void EnsureCreatedIsRepeatable()
    {
        _store.Save("C002", 21000, One);
        _store.EnsureCreated();
        Assert.NotNull(_store.Load(1));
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
