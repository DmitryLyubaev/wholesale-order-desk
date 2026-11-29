using WholesaleOrderDesk.Core;

namespace WholesaleOrderDesk.Tests;

public class CustomerStoreTests
{
    private static string WriteTemp(string text)
    {
        var path = Path.GetTempFileName();
        File.WriteAllText(path, text);
        return path;
    }

    [Fact]
    public void LoadsSevenCustomersFromSharedFile()
    {
        var path = CustomerStore.FindDefaultDataPath(AppContext.BaseDirectory);
        Assert.NotNull(path);
        var customers = CustomerStore.Load(path);
        Assert.Equal(7, customers.Count);
        Assert.Equal("Copper Kettle Caf\u00E9", customers[2].Name);
        Assert.Equal(InvoiceStatus.Cancelled, customers[0].Invoices[2].Status);
        Assert.Equal(PaymentStatus.Pending, customers[0].Payments[1].Status);
    }

    [Fact]
    public void UnknownInvoiceStatusThrowsMentioningIt()
    {
        var path = WriteTemp("{\"customers\":[{\"id\":\"X\",\"name\":\"X\",\"creditLimitCents\":0," +
            "\"invoices\":[{\"id\":\"I\",\"amountCents\":1,\"status\":\"paid\",\"dueDate\":\"2026-01-01\"}],\"payments\":[]}]}");
        try
        {
            var ex = Assert.Throws<CustomerDataException>(() => CustomerStore.Load(path));
            Assert.Contains("paid", ex.Message);
        }
        finally { File.Delete(path); }
    }

    [Fact]
    public void LoadsDueDates()
    {
        var customers = CustomerStore.Load(CustomerStore.FindDefaultDataPath(AppContext.BaseDirectory)!);
        Assert.Equal(new DateOnly(2026, 11, 20), customers[0].Invoices[0].DueDate);
    }

    [Theory]
    [InlineData("")]
    [InlineData(",\"dueDate\":\"2026-02-30\"")]
    [InlineData(",\"dueDate\":5")]
    public void MissingOrInvalidDueDateThrowsNamingInvoice(string dueDateFragment)
    {
        var path = WriteTemp("{\"customers\":[{\"id\":\"X\",\"name\":\"X\",\"creditLimitCents\":0," +
            "\"invoices\":[{\"id\":\"INV-9\",\"amountCents\":1,\"status\":\"open\"" + dueDateFragment +
            "}],\"payments\":[]}]}");
        try
        {
            var ex = Assert.Throws<CustomerDataException>(() => CustomerStore.Load(path));
            Assert.Contains("INV-9", ex.Message);
            Assert.Contains("dueDate", ex.Message);
        }
        finally { File.Delete(path); }
    }

    [Theory]
    [InlineData("[{\"id\":\"INV-NEG\",\"amountCents\":-1,\"status\":\"open\",\"dueDate\":\"2026-01-01\"}]", "[]", "INV-NEG")]
    [InlineData("[]", "[{\"id\":\"PAY-NEG\",\"amountCents\":-1,\"status\":\"cleared\"}]", "PAY-NEG")]
    public void NegativeAmountThrowsNamingItem(string invoices, string payments, string id)
    {
        var path = WriteTemp("{\"customers\":[{\"id\":\"X\",\"name\":\"X\",\"creditLimitCents\":0," +
            "\"invoices\":" + invoices + ",\"payments\":" + payments + "}]}");
        try
        {
            var ex = Assert.Throws<CustomerDataException>(() => CustomerStore.Load(path));
            Assert.Contains(id, ex.Message);
        }
        finally { File.Delete(path); }
    }

    [Fact]
    public void NotJsonThrows()
    {
        var path = WriteTemp("not json");
        try { Assert.Throws<CustomerDataException>(() => CustomerStore.Load(path)); }
        finally { File.Delete(path); }
    }

    [Fact]
    public void MissingFileThrows()
    {
        Assert.Throws<CustomerDataException>(() => CustomerStore.Load(Path.Combine(Path.GetTempPath(), "no-such-customers.json")));
    }
}
