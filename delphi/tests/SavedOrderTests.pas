unit SavedOrderTests;

interface

uses
  DUnitX.TestFramework,
  System.SysUtils,
  IsoDates,
  CreditRules,
  PricingRules,
  OrderStore,
  SavedOrders;

type
  [TestFixture]
  TOrderStoreTests = class
  private
    FPath: string;
    FStore: TOrderStore;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure FirstSaveIsOneThenTwo;
    [Test]
    procedure ResetRestartsNumbering;
    [Test]
    procedure MissingOrderIsNotLoaded;
    [Test]
    procedure SplitOrderLoadsBackInOrder;
    [Test]
    procedure ReplaceOrderReplacesLinesAndTotal;
    [Test]
    procedure ReopeningKeepsOrders;
    [Test]
    procedure TwoOpenStoresShareOneFile;
    [Test]
    procedure ConcurrentSavesAllSucceed;
  end;

  [TestFixture]
  TOrderIdTests = class
  public
    [Test]
    [TestCase('1', '1')]
    [TestCase('001', '001')]
    [TestCase('999999999', '999999999')]
    procedure ValidIds(const Text: string);
    [Test]
    [TestCase('zero', '0')]
    [TestCase('ten digits', '0000000001')]
    [TestCase('negative', '-1')]
    [TestCase('plus', '+1')]
    [TestCase('leading space', ' 1')]
    [TestCase('letters', 'abc')]
    [TestCase('empty', '')]
    procedure InvalidIds(const Text: string);
    [Test]
    procedure FullWidthDigitIsRejected;
  end;

  [TestFixture]
  TSavedOrderLayerTests = class
  private
    FPath: string;
    FStore: TOrderStore;
    FCustomer: TCustomer;
    FProducts: TArray<TProduct>;
    FAsOf: TIsoDate;
    function Priced(const ProductId, Qty: string): TPricingResult;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure Os01SavesApprovedOrder;
    [Test]
    procedure Os02HeldSaveStoresNothing;
    [Test]
    procedure Os05AmendmentCutIsSaved;
    [Test]
    procedure Os07HeldAmendmentChangesNothing;
    [Test]
    procedure AmendingUnpriceableStoredOrderRaisesAndChangesNothing;
  end;

  [TestFixture]
  TSavedOrderJsonTests = class
  private
    FPath: string;
    FStore: TOrderStore;
    FCustomer: TCustomer;
    FProducts: TArray<TProduct>;
    FAsOf: TIsoDate;
    function Priced(const ProductId, Qty: string): TPricingResult;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure SaveOutcomeJson;
    [Test]
    procedure HeldSaveOutcomeJsonHasNullOrderId;
    [Test]
    procedure HeldAmendmentJsonKeepsOrderId;
    [Test]
    procedure StoredOrderJson;
  end;

implementation

uses
  System.Classes,
  System.IOUtils,
  CustomerData,
  ProductData,
  CreditCheckJson;

type
  /// Saves Count orders through its own store; Error holds the first failure, if any.
  TSaverThread = class(TThread)
  private
    FPath: string;
    FCount: Integer;
    FError: string;
  protected
    procedure Execute; override;
  public
    constructor Create(const Path: string; Count: Integer);
    property Error: string read FError;
  end;

constructor TSaverThread.Create(const Path: string; Count: Integer);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FPath := Path;
  FCount := Count;
end;

procedure TSaverThread.Execute;
var
  Store: TOrderStore;
  L: TArray<TStoredLine>;
  I: Integer;
begin
  SetLength(L, 1);
  L[0].ProductId := 'P001';
  L[0].Quantity := 20;
  try
    Store := TOrderStore.Create(FPath);
    try
      for I := 1 to FCount do
        Store.SaveOrder('C002', 21000, L);
    finally
      Store.Free;
    end;
  except
    on E: Exception do
      FError := E.ClassName + ': ' + E.Message;
  end;
end;

function TempDbPath: string;
begin
  Result := TPath.Combine(TPath.GetTempPath, 'wod-' + TGUID.NewGuid.ToString + '.db');
end;

function DataPath(const Name: string): string;
begin
  Result := ExtractFilePath(ParamStr(0)) + '..\..\data\' + Name;
end;

procedure LoadFixtures(out Customer: TCustomer; out Products: TArray<TProduct>;
  out AsOf: TIsoDate);
begin
  Assert.IsTrue(TryFindCustomer(LoadCustomers(DataPath('customers.json')), 'C002', Customer));
  Products := LoadProducts(DataPath('products.json'));
  Assert.IsTrue(TryParseIsoDate('2026-12-01', AsOf));
end;

function MakeLine(const ProductId: string; Qty: Integer): TStoredLine;
begin
  Result.ProductId := ProductId;
  Result.Quantity := Qty;
end;

function PriceOne(const Products: TArray<TProduct>; const ProductId, Qty: string): TPricingResult;
var
  L: TArray<TOrderLineInput>;
begin
  SetLength(L, 1);
  L[0].ProductId := ProductId;
  L[0].QuantityText := Qty;
  Result := PriceOrder(Products, L);
end;

procedure DeleteDb(const Path: string);
begin
  if TFile.Exists(Path) then
    TFile.Delete(Path);
end;

{ TOrderStoreTests }

procedure TOrderStoreTests.Setup;
begin
  FPath := TempDbPath;
  FStore := TOrderStore.Create(FPath);
end;

procedure TOrderStoreTests.TearDown;
begin
  FreeAndNil(FStore);
  DeleteDb(FPath);
end;

procedure TOrderStoreTests.FirstSaveIsOneThenTwo;
var
  L: TArray<TStoredLine>;
begin
  SetLength(L, 1);
  L[0] := MakeLine('P001', 20);
  Assert.AreEqual(Int64(1), FStore.SaveOrder('C002', 21000, L));
  Assert.AreEqual(Int64(2), FStore.SaveOrder('C002', 21000, L));
end;

procedure TOrderStoreTests.ResetRestartsNumbering;
var
  L: TArray<TStoredLine>;
  O: TStoredOrder;
begin
  SetLength(L, 1);
  L[0] := MakeLine('P001', 20);
  FStore.SaveOrder('C002', 21000, L);
  FStore.SaveOrder('C002', 21000, L);
  FStore.Reset;
  Assert.IsFalse(FStore.TryLoadOrder(1, O));
  Assert.AreEqual(Int64(1), FStore.SaveOrder('C002', 21000, L));
end;

procedure TOrderStoreTests.MissingOrderIsNotLoaded;
var
  O: TStoredOrder;
begin
  Assert.IsFalse(FStore.TryLoadOrder(7, O));
end;

procedure TOrderStoreTests.SplitOrderLoadsBackInOrder;
var
  L: TArray<TStoredLine>;
  O: TStoredOrder;
begin
  SetLength(L, 3);
  L[0] := MakeLine('P001', 12);
  L[1] := MakeLine('P001', 8);
  L[2] := MakeLine('P003', 5);
  Assert.AreEqual(Int64(1), FStore.SaveOrder('C002', 30995, L));
  Assert.IsTrue(FStore.TryLoadOrder(1, O));
  Assert.AreEqual(Int64(1), O.OrderId);
  Assert.AreEqual('C002', O.CustomerId);
  Assert.AreEqual(Int64(30995), O.OrderTotalCents);
  Assert.AreEqual(3, Integer(Length(O.Lines)));
  Assert.AreEqual('P001', O.Lines[0].ProductId);
  Assert.AreEqual(12, O.Lines[0].Quantity);
  Assert.AreEqual('P001', O.Lines[1].ProductId);
  Assert.AreEqual(8, O.Lines[1].Quantity);
  Assert.AreEqual('P003', O.Lines[2].ProductId);
  Assert.AreEqual(5, O.Lines[2].Quantity);
end;

procedure TOrderStoreTests.ReplaceOrderReplacesLinesAndTotal;
var
  L, M: TArray<TStoredLine>;
  O: TStoredOrder;
begin
  SetLength(L, 2);
  L[0] := MakeLine('P001', 12);
  L[1] := MakeLine('P003', 5);
  FStore.SaveOrder('C002', 22595, L);
  SetLength(M, 1);
  M[0] := MakeLine('P001', 30);
  FStore.ReplaceOrder(1, 31500, M);
  Assert.IsTrue(FStore.TryLoadOrder(1, O));
  Assert.AreEqual(Int64(31500), O.OrderTotalCents);
  Assert.AreEqual('C002', O.CustomerId);
  Assert.AreEqual(1, Integer(Length(O.Lines)));
  Assert.AreEqual('P001', O.Lines[0].ProductId);
  Assert.AreEqual(30, O.Lines[0].Quantity);
end;

procedure TOrderStoreTests.ReopeningKeepsOrders;
var
  L: TArray<TStoredLine>;
  Other: TOrderStore;
  O: TStoredOrder;
begin
  SetLength(L, 1);
  L[0] := MakeLine('P001', 20);
  FStore.SaveOrder('C002', 21000, L);
  FreeAndNil(FStore);
  Other := TOrderStore.Create(FPath);
  try
    Assert.IsTrue(Other.TryLoadOrder(1, O));
    Assert.AreEqual(Int64(2), Other.SaveOrder('C002', 21000, L));
  finally
    Other.Free;
  end;
end;

procedure TOrderStoreTests.TwoOpenStoresShareOneFile;
var
  L: TArray<TStoredLine>;
  Other: TOrderStore;
  O: TStoredOrder;
begin
  { Two windows of the form, or the form and the command line, keep their stores open on
    one file at the same time. }
  SetLength(L, 1);
  L[0] := MakeLine('P001', 20);
  Other := TOrderStore.Create(FPath);
  try
    Assert.AreEqual(Int64(1), FStore.SaveOrder('C002', 21000, L));
    Assert.AreEqual(Int64(2), Other.SaveOrder('C002', 21000, L));
    Assert.IsTrue(FStore.TryLoadOrder(2, O));
    Assert.IsTrue(Other.TryLoadOrder(1, O));
  finally
    Other.Free;
  end;
end;

procedure TOrderStoreTests.ConcurrentSavesAllSucceed;
const
  PerThread = 50;
var
  A, B: TSaverThread;
  O: TStoredOrder;
begin
  { Each save takes the write lock when it begins (BEGIN IMMEDIATE), so two writers queue
    on the busy timeout instead of failing in a lock upgrade. }
  A := TSaverThread.Create(FPath, PerThread);
  B := TSaverThread.Create(FPath, PerThread);
  try
    A.Start;
    B.Start;
    A.WaitFor;
    B.WaitFor;
    Assert.AreEqual('', A.Error);
    Assert.AreEqual('', B.Error);
  finally
    A.Free;
    B.Free;
  end;
  Assert.IsTrue(FStore.TryLoadOrder(2 * PerThread, O));
  Assert.IsFalse(FStore.TryLoadOrder(2 * PerThread + 1, O));
end;

{ TOrderIdTests }

procedure TOrderIdTests.ValidIds(const Text: string);
var
  Id: Int64;
begin
  Assert.IsTrue(TryParseOrderId(Text, Id));
  if Text = '999999999' then
    Assert.AreEqual(Int64(999999999), Id)
  else
    Assert.AreEqual(Int64(1), Id);
end;

procedure TOrderIdTests.InvalidIds(const Text: string);
var
  Id: Int64;
begin
  Assert.IsFalse(TryParseOrderId(Text, Id));
end;

procedure TOrderIdTests.FullWidthDigitIsRejected;
var
  Id: Int64;
begin
  Assert.IsFalse(TryParseOrderId(Char($FF11), Id));
end;

{ TSavedOrderLayerTests }

function TSavedOrderLayerTests.Priced(const ProductId, Qty: string): TPricingResult;
begin
  Result := PriceOne(FProducts, ProductId, Qty);
end;

procedure TSavedOrderLayerTests.Setup;
begin
  LoadFixtures(FCustomer, FProducts, FAsOf);
  FPath := TempDbPath;
  FStore := TOrderStore.Create(FPath);
end;

procedure TSavedOrderLayerTests.TearDown;
begin
  FreeAndNil(FStore);
  DeleteDb(FPath);
end;

procedure TSavedOrderLayerTests.Os01SavesApprovedOrder;
var
  O: TOrderOutcome;
begin
  O := SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.IsTrue(O.Saved);
  Assert.AreEqual(Int64(1), O.OrderId);
  Assert.IsTrue(O.Result.Decision = dcApprove);
  Assert.AreEqual('Approved: order is within available credit of $3,000.00.', O.Result.ReasonText);
end;

procedure TSavedOrderLayerTests.Os02HeldSaveStoresNothing;
var
  O: TOrderOutcome;
  S: TStoredOrder;
begin
  O := SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P005', '1'), FAsOf, False);
  Assert.IsFalse(O.Saved);
  Assert.AreEqual(Int64(0), O.OrderId);
  Assert.IsTrue(O.Result.Decision = dcHold);
  Assert.IsFalse(FStore.TryLoadOrder(1, S));
end;

procedure TSavedOrderLayerTests.Os05AmendmentCutIsSaved;
var
  O: TOrderOutcome;
  S: TStoredOrder;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '30'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  O := AmendSavedOrder(FStore, S, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.IsTrue(O.Saved);
  Assert.AreEqual(Int64(1), O.OrderId);
  Assert.AreEqual('AMENDMENT_REDUCES_ORDER', O.Result.ReasonCode);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual(Int64(21000), S.OrderTotalCents);
  Assert.AreEqual(20, S.Lines[0].Quantity);
end;

procedure TSavedOrderLayerTests.Os07HeldAmendmentChangesNothing;
var
  O: TOrderOutcome;
  S: TStoredOrder;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  O := AmendSavedOrder(FStore, S, FCustomer, FProducts, Priced('P005', '1'), FAsOf, False);
  Assert.IsFalse(O.Saved);
  Assert.AreEqual(Int64(1), O.OrderId);
  Assert.IsTrue(O.Result.Decision = dcHold);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual(Int64(21000), S.OrderTotalCents);
  Assert.AreEqual(1, Integer(Length(S.Lines)));
  Assert.AreEqual('P001', S.Lines[0].ProductId);
  Assert.AreEqual(20, S.Lines[0].Quantity);
end;

procedure TSavedOrderLayerTests.AmendingUnpriceableStoredOrderRaisesAndChangesNothing;
var
  S: TStoredOrder;
  Catalogue: TArray<TProduct>;
  Amendment: TPricingResult;
  I: Integer;
begin
  { The stored P001 has left the catalogue: the original cannot be priced, which C# and
    Rust answer with 500 STORAGE_ERROR. }
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  SetLength(Catalogue, 0);
  for I := 0 to High(FProducts) do
    if FProducts[I].Id <> 'P001' then
    begin
      SetLength(Catalogue, Length(Catalogue) + 1);
      Catalogue[High(Catalogue)] := FProducts[I];
    end;
  Amendment := PriceOne(Catalogue, 'P003', '5');
  Assert.IsTrue(Amendment.Error = peNone);
  Assert.WillRaise(
    procedure
    begin
      AmendSavedOrder(FStore, S, FCustomer, Catalogue, Amendment, FAsOf, False);
    end, EStoredOrderUnpriced);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual(Int64(21000), S.OrderTotalCents);
  Assert.AreEqual(1, Integer(Length(S.Lines)));
  Assert.AreEqual('P001', S.Lines[0].ProductId);
  Assert.AreEqual(20, S.Lines[0].Quantity);
end;

{ TSavedOrderJsonTests }

function TSavedOrderJsonTests.Priced(const ProductId, Qty: string): TPricingResult;
begin
  Result := PriceOne(FProducts, ProductId, Qty);
end;

procedure TSavedOrderJsonTests.Setup;
begin
  LoadFixtures(FCustomer, FProducts, FAsOf);
  FPath := TempDbPath;
  FStore := TOrderStore.Create(FPath);
end;

procedure TSavedOrderJsonTests.TearDown;
begin
  FreeAndNil(FStore);
  DeleteDb(FPath);
end;

procedure TSavedOrderJsonTests.SaveOutcomeJson;
var
  O: TOrderOutcome;
  Json: string;
begin
  O := SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Json := OutcomeToJson(O, True);
  Assert.IsTrue(Json.StartsWith('{"orderId":1,"saved":true,"result":{"customerId":"C002",'), Json);
  Assert.AreEqual('{"orderId":1,"saved":true,"result":' + ResultToJson(O.Result) + '}', Json);
end;

procedure TSavedOrderJsonTests.HeldSaveOutcomeJsonHasNullOrderId;
var
  O: TOrderOutcome;
  Json: string;
begin
  O := SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P005', '1'), FAsOf, False);
  Json := OutcomeToJson(O, True);
  Assert.IsTrue(Json.StartsWith('{"orderId":null,"saved":false,"result":{'), Json);
end;

procedure TSavedOrderJsonTests.HeldAmendmentJsonKeepsOrderId;
var
  O: TOrderOutcome;
  S: TStoredOrder;
  Json: string;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  O := AmendSavedOrder(FStore, S, FCustomer, FProducts, Priced('P005', '1'), FAsOf, False);
  Json := OutcomeToJson(O, False);
  Assert.IsTrue(Json.StartsWith('{"orderId":1,"saved":false,'), Json);
end;

procedure TSavedOrderJsonTests.StoredOrderJson;
var
  L: TArray<TStoredLine>;
  S: TStoredOrder;
begin
  SetLength(L, 1);
  L[0] := MakeLine('P001', 20);
  FStore.SaveOrder('C002', 21000, L);
  SetLength(L, 3);
  L[0] := MakeLine('P001', 12);
  L[1] := MakeLine('P001', 8);
  L[2] := MakeLine('P003', 5);
  FStore.SaveOrder('C002', 30995, L);
  Assert.IsTrue(FStore.TryLoadOrder(2, S));
  Assert.AreEqual('{"orderId":2,"customerId":"C002","orderTotalCents":30995,"lines":' +
    '[{"productId":"P001","quantity":12},{"productId":"P001","quantity":8},' +
    '{"productId":"P003","quantity":5}]}', StoredOrderToJson(S));
end;

initialization
  TDUnitX.RegisterTestFixture(TOrderStoreTests);
  TDUnitX.RegisterTestFixture(TOrderIdTests);
  TDUnitX.RegisterTestFixture(TSavedOrderLayerTests);
  TDUnitX.RegisterTestFixture(TSavedOrderJsonTests);

end.
