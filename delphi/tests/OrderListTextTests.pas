unit OrderListTextTests;

{ The text of the Saved orders drop-down (release 10). Expected texts are the ones in the design:
  U+00B7 between the parts, U+00D7 in a line, U+2014 for no date. }

interface

uses
  DUnitX.TestFramework,
  OrderStore,
  OrderListText;

type
  [TestFixture]
  TOrderListTextTests = class
  private
    function Line(const ProductId: string; Quantity: Integer): TStoredLine;
  public
    [Test]
    procedure DecemberDateReadsWithEnglishMonth;
    [Test]
    procedure JanuaryDateKeepsTwoDigitDay;
    [Test]
    procedure NoDateReadsAsDash;
    [Test]
    procedure OpenOrderWithOneLine;
    [Test]
    procedure CancelledUndatedOrderShowsFirstTwoLinesAndMore;
  end;

implementation

function TOrderListTextTests.Line(const ProductId: string; Quantity: Integer): TStoredLine;
begin
  Result.ProductId := ProductId;
  Result.Quantity := Quantity;
end;

procedure TOrderListTextTests.DecemberDateReadsWithEnglishMonth;
begin
  Assert.AreEqual('3 Dec 2026', OrderDateText('2026-12-03'));
end;

procedure TOrderListTextTests.JanuaryDateKeepsTwoDigitDay;
begin
  Assert.AreEqual('15 Jan 2026', OrderDateText('2026-01-15'));
end;

procedure TOrderListTextTests.NoDateReadsAsDash;
begin
  Assert.AreEqual(#$2014, OrderDateText(''));
end;

procedure TOrderListTextTests.OpenOrderWithOneLine;
var
  O: TListedOrder;
begin
  O := Default(TListedOrder);
  O.OrderId := 3;
  O.OrderDate := '2026-12-03';
  O.OrderTotalCents := 19990;
  O.Lines := [Line('P003', 10)];
  Assert.AreEqual('3 ' + #$00B7 + ' 3 Dec 2026 ' + #$00B7 + ' open ' + #$00B7 + ' $199.90 ' +
    #$00B7 + ' P003 ' + #$00D7 + ' 10', SavedOrderText(O));
end;

procedure TOrderListTextTests.CancelledUndatedOrderShowsFirstTwoLinesAndMore;
var
  O: TListedOrder;
begin
  O := Default(TListedOrder);
  O.OrderId := 1;
  O.Cancelled := True;
  O.OrderTotalCents := 25000;
  O.Lines := [Line('P001', 20), Line('P003', 5), Line('P002', 1)];
  Assert.AreEqual('1 ' + #$00B7 + ' ' + #$2014 + ' ' + #$00B7 + ' cancelled ' + #$00B7 +
    ' $250.00 ' + #$00B7 + ' P001 ' + #$00D7 + ' 20, P003 ' + #$00D7 + ' 5 +1 more',
    SavedOrderText(O));
end;

initialization
  TDUnitX.RegisterTestFixture(TOrderListTextTests);

end.
