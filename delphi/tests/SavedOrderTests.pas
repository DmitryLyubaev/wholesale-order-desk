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
    [Test]
    procedure OpenOrdersSumCustomerTotalsAndEveryCustomersQuantities;
    [Test]
    procedure OpenOrdersLeaveOutTheExcludedOrder;
    [Test]
    procedure OpenOrdersLeaveOutCancelledOrders;
    [Test]
    procedure OpenOrdersOnAnEmptyFileAreNone;
    [Test]
    procedure OpenQuantitiesComeInProductIdOrder;
    [Test]
    procedure OpenCreditAbove32BitsIsExact;
    [Test]
    procedure CancelThenCancelAgain;
    [Test]
    procedure CancellingMissingOrderIsNotFound;
    [Test]
    procedure CancelledOrderLoadsCancelled;
    [Test]
    procedure NumberingContinuesAfterCancellingNewestOs21;
    [Test]
    procedure ResetClearsCancellations;
    [Test]
    procedure ReleaseSevenFileIsUpgraded;
    [Test]
    procedure ConcurrentChecksOnlyOneSaveApproved;
    [Test]
    procedure SaveStoresTheAsOfDate;
    [Test]
    procedure ListIsNewestDateFirstThenHigherNumber;
    [Test]
    procedure ListHoldsOnlyThatCustomersOrders;
    [Test]
    procedure ListMatchesTheSavedOrderRead;
    [Test]
    procedure AmendmentKeepsTheOrderDate;
    [Test]
    procedure OlderFileGainsTheColumnAndListsUndatedOrdersLast;
    [Test]
    procedure ColumnAddedByAnotherProgramDuringOpenIsNotAddedTwice;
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
    [Test]
    procedure Os14SecondSaveIsHeldForCredit;
    [Test]
    procedure Os17AmendmentLeavesOutItsOwnStock;
    [Test]
    procedure Os18AmendmentLeavesOutItsOwnCredit;
    [Test]
    procedure AmendingCancelledOrderRaisesAndChangesNothing;
    [Test]
    procedure CancelledOrderFreesStockOtherCustomersStillHold;
    [Test]
    procedure NoStoreMeansNoOpenOrders;
    [Test]
    procedure PreviewAnswersAsTheAmendmentAndWritesNothing;
    [Test]
    procedure HeldPreviewWritesNothing;
    [Test]
    procedure PreviewWithAllowPartialMatchesTheAmendment;
    [Test]
    procedure PreviewOfCancelledOrMissingOrderRaisesAndReleasesTheStore;
    [Test]
    procedure DispatchMovesTheOrderFromOpenToInvoice;
    [Test]
    procedure DispatchRefusals;
    [Test]
    procedure NotEnoughStockNamesTheFirstShortProductById;
    [Test]
    procedure OpenOrdersDoNotBlockADispatch;
    [Test]
    procedure DispatchedOrderIsFinal;
    [Test]
    procedure OlderFileGainsTheDispatchTable;
    [Test]
    procedure UndatedOrderDispatchesOnAnyDate;
    [Test]
    procedure SecondStoreSeesTheFirstDispatch;
    [Test]
    procedure CustomerWithDispatchesOwes;
    [Test]
    procedure ResetClearsDispatches;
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
    [Test]
    procedure CancelledStoredOrderJsonOs19;
    [Test]
    procedure UndatedListedOrderJsonWritesNullDate;
    [Test]
    procedure DispatchedOrderJsonWritesTheDispatchDate;
  end;

implementation

uses
  System.Classes,
  System.IOUtils,
  System.SyncObjs,
  FireDAC.Stan.Intf,
  FireDAC.Stan.Option,
  FireDAC.Comp.Client,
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
        Store.SaveOrder('C002', 21000, L, '2026-12-01');
    finally
      Store.Free;
    end;
  except
    on E: Exception do
      FError := E.ClassName + ': ' + E.Message;
  end;
end;

type
  /// Plays the other program opening an older file: on its own connection it takes the write
  /// lock, adds orders.order_date, signals Ready, holds the lock for HoldMs, then commits.
  TColumnAdderThread = class(TThread)
  private
    FPath: string;
    FHoldMs: Integer;
    FReady: TEvent;
    FError: string;
  protected
    procedure Execute; override;
  public
    constructor Create(const Path: string; HoldMs: Integer);
    destructor Destroy; override;
    property Ready: TEvent read FReady;
    property Error: string read FError;
  end;

constructor TColumnAdderThread.Create(const Path: string; HoldMs: Integer);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FPath := Path;
  FHoldMs := HoldMs;
  FReady := TEvent.Create(nil, True, False, '');
end;

destructor TColumnAdderThread.Destroy;
begin
  FReady.Free;
  inherited;
end;

procedure TColumnAdderThread.Execute;
var
  Conn: TFDConnection;
begin
  try
    Conn := TFDConnection.Create(nil);
    try
      Conn.DriverName := 'SQLite';
      Conn.Params.Values['Database'] := FPath;
      Conn.Params.Values['LockingMode'] := 'Normal';
      Conn.Params.Values['Synchronous'] := 'Full';
      Conn.Params.Values['SharedCache'] := 'False';
      Conn.UpdateOptions.LockWait := True;
      Conn.TxOptions.Isolation := xiSnapshot;
      Conn.LoginPrompt := False;
      Conn.Open;
      Conn.StartTransaction;
      Conn.ExecSQL('ALTER TABLE orders ADD COLUMN order_date TEXT');
      FReady.SetEvent;
      Sleep(FHoldMs);
      Conn.Commit;
    finally
      Conn.Free;
    end;
  except
    on E: Exception do
      FError := E.ClassName + ': ' + E.Message;
  end;
  FReady.SetEvent;
end;

type
  /// Runs SaveCheckedOrder once through its own store; Error holds a failure, if any.
  TCheckedSaverThread = class(TThread)
  private
    FPath: string;
    FCustomer: TCustomer;
    FProducts: TArray<TProduct>;
    FPriced: TPricingResult;
    FAsOf: TIsoDate;
    FOutcome: TOrderOutcome;
    FError: string;
  protected
    procedure Execute; override;
  public
    constructor Create(const Path: string; const Customer: TCustomer;
      const Products: TArray<TProduct>; const Priced: TPricingResult; const AsOf: TIsoDate);
    property Outcome: TOrderOutcome read FOutcome;
    property Error: string read FError;
  end;

constructor TCheckedSaverThread.Create(const Path: string; const Customer: TCustomer;
  const Products: TArray<TProduct>; const Priced: TPricingResult; const AsOf: TIsoDate);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FPath := Path;
  FCustomer := Customer;
  FProducts := Products;
  FPriced := Priced;
  FAsOf := AsOf;
end;

procedure TCheckedSaverThread.Execute;
var
  Store: TOrderStore;
begin
  try
    Store := TOrderStore.Create(FPath);
    try
      FOutcome := SaveCheckedOrder(Store, FCustomer, FProducts, FPriced, FAsOf, False);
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

function OneLine(const ProductId: string; Qty: Integer): TArray<TStoredLine>;
begin
  SetLength(Result, 1);
  Result[0] := MakeLine(ProductId, Qty);
end;

/// The open quantity of a product; 0 when it is not listed.
function OpenQuantityOf(const Open: TOpenOrders; const ProductId: string): Integer;
var
  Q: TOpenQuantity;
begin
  Result := 0;
  for Q in Open.Quantities do
    if Q.ProductId = ProductId then
      Inc(Result, Q.Quantity);
end;

procedure DeleteDb(const Path: string);
begin
  if TFile.Exists(Path) then
    TFile.Delete(Path);
end;

/// The dispatched quantity of a product; 0 when it is not listed.
function DispatchedQuantityOf(const Open: TOpenOrders; const ProductId: string): Integer;
var
  Q: TOpenQuantity;
begin
  Result := 0;
  for Q in Open.DispatchedQuantities do
    if Q.ProductId = ProductId then
      Inc(Result, Q.Quantity);
end;

function Day(const Text: string): TIsoDate;
begin
  Assert.IsTrue(TryParseIsoDate(Text, Result));
end;

/// A release 10 file: orders (with order_date), order_lines and cancelled_orders, no
/// dispatched_orders; order 1 (C002, P001 x 20, $210.00) has no date.
procedure CreateReleaseTenFile(const Path: string);
var
  Conn: TFDConnection;
begin
  Conn := TFDConnection.Create(nil);
  try
    Conn.DriverName := 'SQLite';
    Conn.Params.Values['Database'] := Path;
    Conn.LoginPrompt := False;
    Conn.Open;
    Conn.ExecSQL('CREATE TABLE orders (order_id INTEGER PRIMARY KEY, ' +
      'customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL, order_date TEXT)');
    Conn.ExecSQL('CREATE TABLE order_lines (order_id INTEGER NOT NULL REFERENCES ' +
      'orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, ' +
      'quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no))');
    Conn.ExecSQL('CREATE TABLE cancelled_orders (order_id INTEGER PRIMARY KEY REFERENCES ' +
      'orders(order_id))');
    Conn.ExecSQL('INSERT INTO orders VALUES (1, ''C002'', 21000, NULL)');
    Conn.ExecSQL('INSERT INTO order_lines VALUES (1, 1, ''P001'', 20)');
  finally
    Conn.Free;
  end;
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
  Assert.AreEqual(Int64(1), FStore.SaveOrder('C002', 21000, L, '2026-12-01'));
  Assert.AreEqual(Int64(2), FStore.SaveOrder('C002', 21000, L, '2026-12-01'));
end;

procedure TOrderStoreTests.ResetRestartsNumbering;
var
  L: TArray<TStoredLine>;
  O: TStoredOrder;
begin
  SetLength(L, 1);
  L[0] := MakeLine('P001', 20);
  FStore.SaveOrder('C002', 21000, L, '2026-12-01');
  FStore.SaveOrder('C002', 21000, L, '2026-12-01');
  FStore.Reset;
  Assert.IsFalse(FStore.TryLoadOrder(1, O));
  Assert.AreEqual(Int64(1), FStore.SaveOrder('C002', 21000, L, '2026-12-01'));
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
  Assert.AreEqual(Int64(1), FStore.SaveOrder('C002', 30995, L, '2026-12-01'));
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
  FStore.SaveOrder('C002', 22595, L, '2026-12-01');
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
  FStore.SaveOrder('C002', 21000, L, '2026-12-01');
  FreeAndNil(FStore);
  Other := TOrderStore.Create(FPath);
  try
    Assert.IsTrue(Other.TryLoadOrder(1, O));
    Assert.AreEqual(Int64(2), Other.SaveOrder('C002', 21000, L, '2026-12-01'));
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
    Assert.AreEqual(Int64(1), FStore.SaveOrder('C002', 21000, L, '2026-12-01'));
    Assert.AreEqual(Int64(2), Other.SaveOrder('C002', 21000, L, '2026-12-01'));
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

procedure TOrderStoreTests.OpenOrdersSumCustomerTotalsAndEveryCustomersQuantities;
var
  L: TArray<TStoredLine>;
  Open: TOpenOrders;
begin
  FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01');
  SetLength(L, 2);
  L[0] := MakeLine('P001', 12);
  L[1] := MakeLine('P003', 5);
  FStore.SaveOrder('C002', 22595, L, '2026-12-01');
  FStore.SaveOrder('C004', 42000, OneLine('P001', 40), '2026-12-01');
  Open := FStore.OpenOrders('C002', 0);
  Assert.AreEqual(Int64(43595), Open.CreditCents);
  Assert.AreEqual(72, OpenQuantityOf(Open, 'P001'));
  Assert.AreEqual(5, OpenQuantityOf(Open, 'P003'));
  Assert.AreEqual(2, Integer(Length(Open.Quantities)));
  Open := FStore.OpenOrders('C004', 0);
  Assert.AreEqual(Int64(42000), Open.CreditCents);
  Assert.AreEqual(72, OpenQuantityOf(Open, 'P001'));
  Open := FStore.OpenOrders('C001', 0);
  Assert.AreEqual(Int64(0), Open.CreditCents);
  Assert.AreEqual(72, OpenQuantityOf(Open, 'P001'));
end;

procedure TOrderStoreTests.OpenOrdersLeaveOutTheExcludedOrder;
var
  L: TArray<TStoredLine>;
  Open: TOpenOrders;
begin
  FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01');
  SetLength(L, 2);
  L[0] := MakeLine('P001', 12);
  L[1] := MakeLine('P003', 5);
  FStore.SaveOrder('C002', 22595, L, '2026-12-01');
  Open := FStore.OpenOrders('C002', 2);
  Assert.AreEqual(Int64(21000), Open.CreditCents);
  Assert.AreEqual(20, OpenQuantityOf(Open, 'P001'));
  Assert.AreEqual(1, Integer(Length(Open.Quantities)));
end;

procedure TOrderStoreTests.OpenOrdersLeaveOutCancelledOrders;
var
  O: TStoredOrder;
  Open: TOpenOrders;
begin
  { Review Focus 4: C004's P001 x 40 is open; C002's P001 x 10 is cancelled. }
  FStore.SaveOrder('C004', 42000, OneLine('P001', 40), '2026-12-01');
  FStore.SaveOrder('C002', 10500, OneLine('P001', 10), '2026-12-01');
  Assert.IsTrue(FStore.CancelOrder(2, O) = crCancelled);
  Open := FStore.OpenOrders('C002', 0);
  Assert.AreEqual(Int64(0), Open.CreditCents);
  Assert.AreEqual(40, OpenQuantityOf(Open, 'P001'));
end;

procedure TOrderStoreTests.OpenOrdersOnAnEmptyFileAreNone;
var
  Open: TOpenOrders;
begin
  Open := FStore.OpenOrders('C002', 0);
  Assert.AreEqual(Int64(0), Open.CreditCents);
  Assert.AreEqual(0, Integer(Length(Open.Quantities)));
end;

procedure TOrderStoreTests.OpenQuantitiesComeInProductIdOrder;
var
  L: TArray<TStoredLine>;
  Open: TOpenOrders;
begin
  SetLength(L, 2);
  L[0] := MakeLine('P003', 5);
  L[1] := MakeLine('P001', 12);
  FStore.SaveOrder('C004', 22595, L, '2026-12-01');
  FStore.SaveOrder('C002', 1999, OneLine('P002', 1), '2026-12-01');
  Open := FStore.OpenOrders('C002', 0);
  Assert.AreEqual(3, Integer(Length(Open.Quantities)));
  Assert.AreEqual('P001', Open.Quantities[0].ProductId);
  Assert.AreEqual(12, Open.Quantities[0].Quantity);
  Assert.AreEqual('P002', Open.Quantities[1].ProductId);
  Assert.AreEqual(1, Open.Quantities[1].Quantity);
  Assert.AreEqual('P003', Open.Quantities[2].ProductId);
  Assert.AreEqual(5, Open.Quantities[2].Quantity);
end;

procedure TOrderStoreTests.OpenCreditAbove32BitsIsExact;
var
  Open: TOpenOrders;
begin
  FStore.SaveOrder('C002', 3000000000, OneLine('P001', 1), '2026-12-01');
  FStore.SaveOrder('C002', 1000000001, OneLine('P001', 1), '2026-12-01');
  Open := FStore.OpenOrders('C002', 0);
  Assert.AreEqual(Int64(4000000001), Open.CreditCents);
  Assert.AreEqual(2, OpenQuantityOf(Open, 'P001'));
end;

procedure TOrderStoreTests.CancelThenCancelAgain;
var
  O: TStoredOrder;
begin
  FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01');
  Assert.IsTrue(FStore.CancelOrder(1, O) = crCancelled);
  Assert.AreEqual(Int64(1), O.OrderId);
  Assert.AreEqual('C002', O.CustomerId);
  Assert.AreEqual(Int64(21000), O.OrderTotalCents);
  Assert.IsTrue(O.Cancelled);
  Assert.AreEqual(1, Integer(Length(O.Lines)));
  Assert.IsTrue(FStore.CancelOrder(1, O) = crAlreadyCancelled);
end;

procedure TOrderStoreTests.CancellingMissingOrderIsNotFound;
var
  O: TStoredOrder;
begin
  FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01');
  Assert.IsTrue(FStore.CancelOrder(5, O) = crNotFound);
  Assert.IsTrue(FStore.TryLoadOrder(1, O));
  Assert.IsFalse(O.Cancelled);
end;

procedure TOrderStoreTests.CancelledOrderLoadsCancelled;
var
  O: TStoredOrder;
begin
  FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01');
  FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01');
  Assert.IsTrue(FStore.CancelOrder(1, O) = crCancelled);
  Assert.IsTrue(FStore.TryLoadOrder(1, O));
  Assert.IsTrue(O.Cancelled);
  Assert.AreEqual(Int64(21000), O.OrderTotalCents);
  Assert.AreEqual(20, O.Lines[0].Quantity);
  Assert.IsTrue(FStore.TryLoadOrder(2, O));
  Assert.IsFalse(O.Cancelled);
end;

procedure TOrderStoreTests.NumberingContinuesAfterCancellingNewestOs21;
var
  O: TStoredOrder;
begin
  FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01');
  Assert.AreEqual(Int64(2), FStore.SaveOrder('C002', 9995, OneLine('P003', 5), '2026-12-01'));
  Assert.IsTrue(FStore.CancelOrder(2, O) = crCancelled);
  Assert.AreEqual(Int64(3), FStore.SaveOrder('C002', 9995, OneLine('P003', 5), '2026-12-01'));
  Assert.IsTrue(FStore.TryLoadOrder(2, O));
  Assert.IsTrue(O.Cancelled);
end;

procedure TOrderStoreTests.ResetClearsCancellations;
var
  O: TStoredOrder;
begin
  FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01');
  Assert.IsTrue(FStore.CancelOrder(1, O) = crCancelled);
  FStore.Reset;
  Assert.AreEqual(Int64(1), FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01'));
  Assert.IsTrue(FStore.TryLoadOrder(1, O));
  Assert.IsFalse(O.Cancelled);
end;

procedure TOrderStoreTests.ReleaseSevenFileIsUpgraded;
var
  Path: string;
  Conn: TFDConnection;
  Store: TOrderStore;
  O: TStoredOrder;
  Open: TOpenOrders;
begin
  { Review Focus 3: a file written by release 7 has orders and order_lines only. }
  Path := TempDbPath;
  try
    Conn := TFDConnection.Create(nil);
    try
      Conn.DriverName := 'SQLite';
      Conn.Params.Values['Database'] := Path;
      Conn.LoginPrompt := False;
      Conn.Open;
      Conn.ExecSQL('CREATE TABLE orders (order_id INTEGER PRIMARY KEY, ' +
        'customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL)');
      Conn.ExecSQL('CREATE TABLE order_lines (order_id INTEGER NOT NULL REFERENCES ' +
        'orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, ' +
        'quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no))');
      Conn.ExecSQL('INSERT INTO orders VALUES (1, ''C002'', 21000)');
      Conn.ExecSQL('INSERT INTO order_lines VALUES (1, 1, ''P001'', 20)');
    finally
      Conn.Free;
    end;
    Store := TOrderStore.Create(Path);
    try
      Assert.IsTrue(Store.TryLoadOrder(1, O));
      Assert.IsFalse(O.Cancelled);
      Assert.AreEqual(Int64(21000), O.OrderTotalCents);
      Assert.AreEqual(20, O.Lines[0].Quantity);
      Open := Store.OpenOrders('C002', 0);
      Assert.AreEqual(Int64(21000), Open.CreditCents);
      Assert.AreEqual(20, OpenQuantityOf(Open, 'P001'));
      Assert.IsTrue(Store.CancelOrder(1, O) = crCancelled);
      Assert.AreEqual(Int64(0), Store.OpenOrders('C002', 0).CreditCents);
    finally
      Store.Free;
    end;
  finally
    DeleteDb(Path);
  end;
end;

procedure TOrderStoreTests.SaveStoresTheAsOfDate;
var
  L: TArray<TListedOrder>;
begin
  FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-03');
  L := FStore.ListOrders('C002');
  Assert.AreEqual(1, Integer(Length(L)));
  Assert.AreEqual('2026-12-03', L[0].OrderDate);
end;

procedure TOrderStoreTests.ListIsNewestDateFirstThenHigherNumber;
var
  L: TArray<TListedOrder>;
  O: TStoredOrder;
begin
  { OS-28: the newest date comes first, not the newest number. }
  FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01');
  FStore.SaveOrder('C002', 19990, OneLine('P003', 10), '2026-12-03');
  FStore.SaveOrder('C002', 15750, OneLine('P001', 15), '2026-12-02');
  L := FStore.ListOrders('C002');
  Assert.AreEqual(3, Integer(Length(L)));
  Assert.AreEqual(Int64(2), L[0].OrderId);
  Assert.AreEqual(Int64(3), L[1].OrderId);
  Assert.AreEqual(Int64(1), L[2].OrderId);
  { OS-29: the same date lists the higher number first; a cancelled order stays listed. }
  FStore.Reset;
  FStore.SaveOrder('C002', 9995, OneLine('P003', 5), '2026-12-02');
  FStore.SaveOrder('C002', 11994, OneLine('P003', 6), '2026-12-02');
  Assert.IsTrue(FStore.CancelOrder(1, O) = crCancelled);
  L := FStore.ListOrders('C002');
  Assert.AreEqual(2, Integer(Length(L)));
  Assert.AreEqual(Int64(2), L[0].OrderId);
  Assert.IsFalse(L[0].Cancelled);
  Assert.AreEqual(Int64(1), L[1].OrderId);
  Assert.IsTrue(L[1].Cancelled);
end;

procedure TOrderStoreTests.ListHoldsOnlyThatCustomersOrders;
var
  L: TArray<TListedOrder>;
begin
  FStore.SaveOrder('C002', 7996, OneLine('P003', 4), '2026-12-01');
  FStore.SaveOrder('C004', 21000, OneLine('P001', 20), '2026-12-01');
  L := FStore.ListOrders('C002');
  Assert.AreEqual(1, Integer(Length(L)));
  Assert.AreEqual(Int64(1), L[0].OrderId);
  L := FStore.ListOrders('C004');
  Assert.AreEqual(1, Integer(Length(L)));
  Assert.AreEqual(Int64(2), L[0].OrderId);
  Assert.AreEqual(0, Integer(Length(FStore.ListOrders('C003'))));
end;

procedure TOrderStoreTests.ListMatchesTheSavedOrderRead;
var
  Lines: TArray<TStoredLine>;
  L: TArray<TListedOrder>;
  O, Cancelled: TStoredOrder;
  I, J: Integer;
begin
  SetLength(Lines, 3);
  Lines[0] := MakeLine('P001', 12);
  Lines[1] := MakeLine('P001', 8);
  Lines[2] := MakeLine('P003', 5);
  FStore.SaveOrder('C002', 30995, Lines, '2026-12-01');
  FStore.SaveOrder('C002', 7996, OneLine('P003', 4), '2026-12-02');
  FStore.CancelOrder(2, Cancelled);
  L := FStore.ListOrders('C002');
  Assert.AreEqual(2, Integer(Length(L)));
  for I := 0 to High(L) do
  begin
    Assert.IsTrue(FStore.TryLoadOrder(L[I].OrderId, O));
    Assert.AreEqual(O.OrderTotalCents, L[I].OrderTotalCents);
    Assert.AreEqual(O.Cancelled, L[I].Cancelled);
    Assert.AreEqual(Integer(Length(O.Lines)), Integer(Length(L[I].Lines)));
    for J := 0 to High(O.Lines) do
    begin
      Assert.AreEqual(O.Lines[J].ProductId, L[I].Lines[J].ProductId);
      Assert.AreEqual(O.Lines[J].Quantity, L[I].Lines[J].Quantity);
    end;
  end;
end;

procedure TOrderStoreTests.AmendmentKeepsTheOrderDate;
var
  Customer: TCustomer;
  Products: TArray<TProduct>;
  AsOf, Later: TIsoDate;
  S: TStoredOrder;
  L: TArray<TListedOrder>;
begin
  LoadFixtures(Customer, Products, AsOf);
  Assert.IsTrue(TryParseIsoDate('2026-12-05', Later));
  SaveCheckedOrder(FStore, Customer, Products, PriceOne(Products, 'P001', '30'), AsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.IsTrue(AmendSavedOrder(FStore, S, Customer, Products, PriceOne(Products, 'P001', '20'),
    Later, False).Saved);
  L := FStore.ListOrders('C002');
  Assert.AreEqual(1, Integer(Length(L)));
  Assert.AreEqual('2026-12-01', L[0].OrderDate);
  Assert.AreEqual(Int64(21000), L[0].OrderTotalCents);
  Assert.AreEqual(20, L[0].Lines[0].Quantity);
end;

procedure TOrderStoreTests.OlderFileGainsTheColumnAndListsUndatedOrdersLast;
var
  Path: string;
  Conn: TFDConnection;
  First, Second: TOrderStore;
  L: TArray<TListedOrder>;
begin
  { A release 9 file has no order_date column on orders. }
  Path := TempDbPath;
  try
    Conn := TFDConnection.Create(nil);
    try
      Conn.DriverName := 'SQLite';
      Conn.Params.Values['Database'] := Path;
      Conn.LoginPrompt := False;
      Conn.Open;
      Conn.ExecSQL('CREATE TABLE orders (order_id INTEGER PRIMARY KEY, ' +
        'customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL)');
      Conn.ExecSQL('CREATE TABLE order_lines (order_id INTEGER NOT NULL REFERENCES ' +
        'orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, ' +
        'quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no))');
      Conn.ExecSQL('CREATE TABLE cancelled_orders (order_id INTEGER PRIMARY KEY REFERENCES ' +
        'orders(order_id))');
      Conn.ExecSQL('INSERT INTO orders VALUES (1, ''C002'', 21000)');
      Conn.ExecSQL('INSERT INTO order_lines VALUES (1, 1, ''P001'', 20)');
    finally
      Conn.Free;
    end;
    First := TOrderStore.Create(Path);
    try
      Second := TOrderStore.Create(Path);
      try
        Assert.AreEqual(Int64(2), Second.SaveOrder('C002', 7996, OneLine('P003', 4),
          '2026-12-01'));
      finally
        Second.Free;
      end;
      L := First.ListOrders('C002');
      Assert.AreEqual(2, Integer(Length(L)));
      Assert.AreEqual(Int64(2), L[0].OrderId);
      Assert.AreEqual('2026-12-01', L[0].OrderDate);
      Assert.AreEqual(Int64(1), L[1].OrderId);
      Assert.AreEqual('', L[1].OrderDate);
    finally
      First.Free;
    end;
  finally
    DeleteDb(Path);
  end;
end;

procedure TOrderStoreTests.ColumnAddedByAnotherProgramDuringOpenIsNotAddedTwice;
var
  Path: string;
  Conn: TFDConnection;
  Adder: TColumnAdderThread;
  Store: TOrderStore;
  L: TArray<TListedOrder>;
begin
  { The other program holds the write lock with the column added but not committed, so the
    unlocked check in Create sees no column; the check repeated inside Create's own write
    transaction must see the column once the other program commits, and skip the ALTER. }
  Path := TempDbPath;
  try
    Conn := TFDConnection.Create(nil);
    try
      Conn.DriverName := 'SQLite';
      Conn.Params.Values['Database'] := Path;
      Conn.LoginPrompt := False;
      Conn.Open;
      Conn.ExecSQL('CREATE TABLE orders (order_id INTEGER PRIMARY KEY, ' +
        'customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL)');
      Conn.ExecSQL('CREATE TABLE order_lines (order_id INTEGER NOT NULL REFERENCES ' +
        'orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, ' +
        'quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no))');
      Conn.ExecSQL('CREATE TABLE cancelled_orders (order_id INTEGER PRIMARY KEY REFERENCES ' +
        'orders(order_id))');
      Conn.ExecSQL('INSERT INTO orders VALUES (1, ''C002'', 21000)');
      Conn.ExecSQL('INSERT INTO order_lines VALUES (1, 1, ''P001'', 20)');
    finally
      Conn.Free;
    end;
    Adder := TColumnAdderThread.Create(Path, 500);
    try
      Adder.Start;
      try
        Assert.IsTrue(Adder.Ready.WaitFor(10000) = wrSignaled);
        Store := TOrderStore.Create(Path);
        try
          Assert.AreEqual(Int64(2), Store.SaveOrder('C002', 7996, OneLine('P003', 4),
            '2026-12-01'));
          L := Store.ListOrders('C002');
          Assert.AreEqual(2, Integer(Length(L)));
          Assert.AreEqual('2026-12-01', L[0].OrderDate);
          Assert.AreEqual('', L[1].OrderDate);
        finally
          Store.Free;
        end;
      finally
        Adder.WaitFor;
      end;
      Assert.AreEqual('', Adder.Error);
    finally
      Adder.Free;
    end;
  finally
    DeleteDb(Path);
  end;
end;

procedure TOrderStoreTests.ConcurrentChecksOnlyOneSaveApproved;
var
  Customer: TCustomer;
  Products: TArray<TProduct>;
  AsOf: TIsoDate;
  Priced: TPricingResult;
  A, B: TCheckedSaverThread;
  Approved, Held: TOrderOutcome;
  O: TStoredOrder;
begin
  { Review Focus 2: each thread saves C002 P003 x 100 ($1,999.00) through its own store. The
    open orders are read inside the write transaction, so the second writer waits and then
    sees the first writer's order. }
  LoadFixtures(Customer, Products, AsOf);
  Priced := PriceOne(Products, 'P003', '100');
  A := TCheckedSaverThread.Create(FPath, Customer, Products, Priced, AsOf);
  B := TCheckedSaverThread.Create(FPath, Customer, Products, Priced, AsOf);
  try
    A.Start;
    B.Start;
    A.WaitFor;
    B.WaitFor;
    Assert.AreEqual('', A.Error);
    Assert.AreEqual('', B.Error);
    Assert.IsTrue(A.Outcome.Saved <> B.Outcome.Saved, 'exactly one save must be approved');
    if A.Outcome.Saved then
    begin
      Approved := A.Outcome;
      Held := B.Outcome;
    end
    else
    begin
      Approved := B.Outcome;
      Held := A.Outcome;
    end;
  finally
    A.Free;
    B.Free;
  end;
  Assert.AreEqual(Int64(1), Approved.OrderId);
  Assert.AreEqual('Approved: order is within available credit of $3,000.00.',
    Approved.Result.ReasonText);
  Assert.AreEqual(Int64(0), Held.OrderId);
  Assert.AreEqual('Held: order exceeds available credit of $1,001.00 ($1,999.00 on open orders) ' +
    'by $998.00.', Held.Result.ReasonText);
  Assert.IsFalse(FStore.TryLoadOrder(2, O));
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

procedure TSavedOrderLayerTests.Os14SecondSaveIsHeldForCredit;
var
  O: TOrderOutcome;
  S: TStoredOrder;
begin
  O := SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P003', '100'), FAsOf, False);
  Assert.IsTrue(O.Saved);
  O := SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P003', '60'), FAsOf, False);
  Assert.IsFalse(O.Saved);
  Assert.AreEqual(Int64(0), O.OrderId);
  Assert.AreEqual(Int64(100100), O.Result.AvailableCreditCents);
  Assert.AreEqual(Int64(19840), O.Result.ShortfallCents);
  Assert.AreEqual('Held: order exceeds available credit of $1,001.00 ($1,999.00 on open orders) ' +
    'by $198.40.', O.Result.ReasonText);
  Assert.IsFalse(FStore.TryLoadOrder(2, S));
end;

procedure TSavedOrderLayerTests.Os17AmendmentLeavesOutItsOwnStock;
var
  O: TOrderOutcome;
  S: TStoredOrder;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '55'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  O := AmendSavedOrder(FStore, S, FCustomer, FProducts, Priced('P001', '58'), FAsOf, False);
  Assert.IsTrue(O.Saved);
  Assert.AreEqual(58, O.Result.Lines[0].AllocatedQuantity);
  Assert.AreEqual('Approved: order is within available credit of $3,000.00. ' +
    'The amendment adds $27.00.', O.Result.ReasonText);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual(Int64(52200), S.OrderTotalCents);
  Assert.AreEqual(58, S.Lines[0].Quantity);
end;

procedure TSavedOrderLayerTests.Os18AmendmentLeavesOutItsOwnCredit;
var
  O: TOrderOutcome;
  S: TStoredOrder;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P003', '140'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  O := AmendSavedOrder(FStore, S, FCustomer, FProducts, Priced('P003', '145'), FAsOf, False);
  Assert.IsTrue(O.Saved);
  Assert.AreEqual(Int64(300000), O.Result.AvailableCreditCents);
  Assert.AreEqual('Approved: order is within available credit of $3,000.00. ' +
    'The amendment adds $99.95.', O.Result.ReasonText);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual(Int64(289855), S.OrderTotalCents);
end;

procedure TSavedOrderLayerTests.AmendingCancelledOrderRaisesAndChangesNothing;
var
  S, C: TStoredOrder;
begin
  { The order was loaded, then cancelled elsewhere before the amendment was saved. }
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.IsTrue(FStore.CancelOrder(1, C) = crCancelled);
  Assert.WillRaise(
    procedure
    begin
      AmendSavedOrder(FStore, S, FCustomer, FProducts, Priced('P001', '15'), FAsOf, False);
    end, EStoredOrderCancelled);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.IsTrue(S.Cancelled);
  Assert.AreEqual(Int64(21000), S.OrderTotalCents);
  Assert.AreEqual(20, S.Lines[0].Quantity);
end;

procedure AssertSameResult(const Expected, Actual: TCreditCheckResult);
var
  I: Integer;
begin
  Assert.IsTrue(Expected.Decision = Actual.Decision);
  Assert.AreEqual(Expected.ReasonCode, Actual.ReasonCode);
  Assert.AreEqual(Expected.ReasonText, Actual.ReasonText);
  Assert.AreEqual(Expected.OrderTotalCents, Actual.OrderTotalCents);
  Assert.AreEqual(Expected.AvailableCreditCents, Actual.AvailableCreditCents);
  Assert.AreEqual(Expected.ShortfallCents, Actual.ShortfallCents);
  Assert.AreEqual(Expected.HasAmendment, Actual.HasAmendment);
  Assert.AreEqual(Expected.OriginalTotalCents, Actual.OriginalTotalCents);
  Assert.AreEqual(Expected.AmendmentDeltaCents, Actual.AmendmentDeltaCents);
  Assert.AreEqual(Expected.HasPartialTotals, Actual.HasPartialTotals);
  Assert.AreEqual(Expected.ShipTotalCents, Actual.ShipTotalCents);
  Assert.AreEqual(Expected.BackOrderTotalCents, Actual.BackOrderTotalCents);
  Assert.AreEqual(Length(Expected.Lines), Length(Actual.Lines));
  for I := 0 to High(Expected.Lines) do
  begin
    Assert.AreEqual(Expected.Lines[I].ProductId, Actual.Lines[I].ProductId);
    Assert.AreEqual(Expected.Lines[I].Quantity, Actual.Lines[I].Quantity);
    Assert.AreEqual(Expected.Lines[I].AllocatedQuantity, Actual.Lines[I].AllocatedQuantity);
    Assert.AreEqual(Expected.Lines[I].ShortQuantity, Actual.Lines[I].ShortQuantity);
  end;
end;

procedure TSavedOrderLayerTests.PreviewAnswersAsTheAmendmentAndWritesNothing;
var
  P, A: TOrderOutcome;
  S: TStoredOrder;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '55'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  P := PreviewAmendment(FStore, S, FCustomer, FProducts, Priced('P001', '58'), FAsOf, False);
  Assert.IsFalse(P.Saved);
  Assert.AreEqual(Int64(1), P.OrderId);
  Assert.IsTrue(P.Result.Decision = dcApprove);
  Assert.AreEqual('Approved: order is within available credit of $3,000.00. ' +
    'The amendment adds $27.00.', P.Result.ReasonText);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual(Int64(49500), S.OrderTotalCents);
  Assert.AreEqual(55, S.Lines[0].Quantity);
  A := AmendSavedOrder(FStore, S, FCustomer, FProducts, Priced('P001', '58'), FAsOf, False);
  Assert.IsTrue(A.Saved);
  AssertSameResult(P.Result, A.Result);
end;

procedure TSavedOrderLayerTests.HeldPreviewWritesNothing;
var
  P: TOrderOutcome;
  S: TStoredOrder;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P003', '140'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  P := PreviewAmendment(FStore, S, FCustomer, FProducts, Priced('P003', '160'), FAsOf, False);
  Assert.IsFalse(P.Saved);
  Assert.IsTrue(P.Result.Decision = dcHold);
  Assert.AreEqual(Int64(19840), P.Result.ShortfallCents);
  Assert.AreEqual('Held: order exceeds available credit of $3,000.00 by $198.40. ' +
    'The amendment adds $399.80.', P.Result.ReasonText);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual(Int64(279860), S.OrderTotalCents);
  Assert.AreEqual(140, S.Lines[0].Quantity);
end;

procedure TSavedOrderLayerTests.PreviewWithAllowPartialMatchesTheAmendment;
var
  P, A: TOrderOutcome;
  S: TStoredOrder;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '40'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  P := PreviewAmendment(FStore, S, FCustomer, FProducts, Priced('P001', '61'), FAsOf, True);
  Assert.IsFalse(P.Saved);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual(40, S.Lines[0].Quantity);
  A := AmendSavedOrder(FStore, S, FCustomer, FProducts, Priced('P001', '61'), FAsOf, True);
  Assert.IsTrue(A.Saved);
  Assert.IsTrue(P.Result.HasPartialTotals);
  AssertSameResult(P.Result, A.Result);
end;

procedure TSavedOrderLayerTests.PreviewOfCancelledOrMissingOrderRaisesAndReleasesTheStore;
var
  S, Ghost, C: TStoredOrder;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.IsTrue(FStore.CancelOrder(1, C) = crCancelled);
  Assert.WillRaise(
    procedure
    begin
      PreviewAmendment(FStore, S, FCustomer, FProducts, Priced('P001', '15'), FAsOf, False);
    end, EStoredOrderCancelled);
  Assert.AreEqual(Int64(2), FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01'));
  Ghost := S;
  Ghost.OrderId := 7;
  Assert.WillRaise(
    procedure
    begin
      PreviewAmendment(FStore, Ghost, FCustomer, FProducts, Priced('P001', '15'), FAsOf, False);
    end, EStoredOrderNotFound);
  Assert.AreEqual(Int64(3), FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01'));
end;

procedure TSavedOrderLayerTests.CancelledOrderFreesStockOtherCustomersStillHold;
var
  S: TStoredOrder;
  R: TCreditCheckResult;
begin
  { Review Focus 4: C004's P001 x 40 is open; C002's own P001 x 10 is cancelled. }
  FStore.SaveOrder('C004', 42000, OneLine('P001', 40), '2026-12-01');
  FStore.SaveOrder('C002', 10500, OneLine('P001', 10), '2026-12-01');
  Assert.IsTrue(FStore.CancelOrder(2, S) = crCancelled);
  R := CheckPricedOrder(FCustomer, FProducts, Priced('P001', '21'), FAsOf, False,
    OpenOrdersFor(FStore, 'C002'));
  Assert.AreEqual(Int64(300000), R.AvailableCreditCents);
  Assert.AreEqual('Held: not enough stock of P001 (21 ordered, 20 available, ' +
    '40 on open orders).', R.ReasonText);
end;

procedure TSavedOrderLayerTests.NoStoreMeansNoOpenOrders;
var
  Open: TOpenOrders;
begin
  Open := OpenOrdersFor(nil, 'C002');
  Assert.AreEqual(Int64(0), Open.CreditCents);
  Assert.AreEqual(0, Integer(Length(Open.Quantities)));
end;

procedure TSavedOrderLayerTests.DispatchMovesTheOrderFromOpenToInvoice;
var
  S: TStoredOrder;
  Msg: string;
  Open: TOpenOrders;
begin
  Assert.IsTrue(SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf,
    False).Saved);
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, FAsOf, S, Msg) = drDispatched);
  Assert.AreEqual('', Msg);
  Assert.AreEqual(Int64(1), S.OrderId);
  Assert.AreEqual('2026-12-01', S.DispatchDate);
  Assert.IsFalse(S.Cancelled);
  Open := FStore.OpenOrders('C002', 0);
  Assert.AreEqual(Int64(0), Open.CreditCents);
  Assert.AreEqual(0, OpenQuantityOf(Open, 'P001'));
  Assert.AreEqual(1, Integer(Length(Open.DispatchedInvoices)));
  Assert.AreEqual('ORD-1', Open.DispatchedInvoices[0].Id);
  Assert.AreEqual(Int64(21000), Open.DispatchedInvoices[0].AmountCents);
  Assert.IsTrue(Open.DispatchedInvoices[0].Status = isOpen);
  Assert.AreEqual('2026-12-31', IsoDateText(Open.DispatchedInvoices[0].DueDate));
  Assert.AreEqual(20, DispatchedQuantityOf(Open, 'P001'));
  { Another customer's check owes nothing for it but sees its stock gone. }
  Open := FStore.OpenOrders('C004', 0);
  Assert.AreEqual(0, Integer(Length(Open.DispatchedInvoices)));
  Assert.AreEqual(20, DispatchedQuantityOf(Open, 'P001'));
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual('2026-12-01', S.DispatchDate);
  Assert.AreEqual('2026-12-01', S.OrderDate);
  Assert.AreEqual(20, S.Lines[0].Quantity);
end;

procedure TSavedOrderLayerTests.DispatchRefusals;
var
  S, C: TStoredOrder;
  Msg: string;

  procedure AssertNothingDispatched;
  var
    Open: TOpenOrders;
  begin
    Open := FStore.OpenOrders('C002', 0);
    Assert.AreEqual(0, Integer(Length(Open.DispatchedInvoices)));
    Assert.AreEqual(0, Integer(Length(Open.DispatchedQuantities)));
  end;

begin
  Assert.IsTrue(DispatchSavedOrder(FStore, 7, FProducts, FAsOf, S, Msg) = drNotFound);
  Assert.AreEqual('No saved order with that number.', Msg);
  Assert.IsTrue(SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf,
    False).Saved);
  Assert.IsTrue(SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P003', '5'), FAsOf,
    False).Saved);
  Assert.IsTrue(FStore.CancelOrder(2, C) = crCancelled);
  Assert.IsTrue(DispatchSavedOrder(FStore, 2, FProducts, FAsOf, S, Msg) = drCancelled);
  Assert.AreEqual('That order is cancelled.', Msg);
  Assert.IsTrue(S.Cancelled);
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, Day('2026-11-30'), S, Msg) =
    drBeforeOrderDate);
  Assert.AreEqual('The dispatch date is before the order date.', Msg);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual('', S.DispatchDate);
  AssertNothingDispatched;
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, FAsOf, S, Msg) = drDispatched);
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, Day('2026-12-05'), S, Msg) =
    drAlreadyDispatched);
  Assert.AreEqual('That order is dispatched.', Msg);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual('2026-12-01', S.DispatchDate);

  { OS-36: 61 ordered with 60 in the warehouse. }
  FStore.Reset;
  Assert.IsTrue(SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '61'), FAsOf,
    True).Saved);
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, FAsOf, S, Msg) = drNotEnoughStock);
  Assert.AreEqual('Not enough stock to dispatch order 1: P001 (61 ordered, 60 on hand).', Msg);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual('', S.DispatchDate);
  AssertNothingDispatched;

  { Review Focus 4: one product split across two lines is summed. }
  FStore.Reset;
  FStore.SaveOrder('C002', 54900, [MakeLine('P001', 30), MakeLine('P001', 31)], '2026-12-01');
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, FAsOf, S, Msg) = drNotEnoughStock);
  Assert.AreEqual('Not enough stock to dispatch order 1: P001 (61 ordered, 60 on hand).', Msg);
  AssertNothingDispatched;
end;

procedure TSavedOrderLayerTests.NotEnoughStockNamesTheFirstShortProductById;
var
  Catalogue: TArray<TProduct>;
  S: TStoredOrder;
  Msg: string;
  I: Integer;
begin
  { P003 is the first line but P001 comes first in product id order; both are short here. }
  Catalogue := Copy(FProducts);
  for I := 0 to High(Catalogue) do
    if Catalogue[I].Id = 'P003' then
      Catalogue[I].AvailableQuantity := 4;
  FStore.SaveOrder('C002', 64895, [MakeLine('P003', 5), MakeLine('P001', 61)], '2026-12-01');
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, Catalogue, FAsOf, S, Msg) = drNotEnoughStock);
  Assert.AreEqual('Not enough stock to dispatch order 1: P001 (61 ordered, 60 on hand).', Msg);
end;

procedure TSavedOrderLayerTests.OpenOrdersDoNotBlockADispatch;
var
  O: TOrderOutcome;
  S: TStoredOrder;
  Msg: string;
begin
  { OS-37: order 2 holds 40 of P001 open and 1 on back order; order 1 still ships. }
  O := SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.AreEqual(Int64(1), O.OrderId);
  O := SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '41'), FAsOf, True);
  Assert.AreEqual(Int64(2), O.OrderId);
  Assert.AreEqual(Int64(43050), O.Result.OrderTotalCents);
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, FAsOf, S, Msg) = drDispatched);
  Assert.IsTrue(DispatchSavedOrder(FStore, 2, FProducts, FAsOf, S, Msg) = drNotEnoughStock);
  Assert.AreEqual('Not enough stock to dispatch order 2: P001 (41 ordered, 40 on hand).', Msg);
end;

procedure TSavedOrderLayerTests.DispatchedOrderIsFinal;
var
  S, D, C: TStoredOrder;
  Msg: string;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, FAsOf, D, Msg) = drDispatched);
  Assert.WillRaise(
    procedure
    begin
      AmendSavedOrder(FStore, S, FCustomer, FProducts, Priced('P001', '25'), FAsOf, False);
    end, EStoredOrderDispatched);
  Assert.WillRaise(
    procedure
    begin
      PreviewAmendment(FStore, S, FCustomer, FProducts, Priced('P001', '25'), FAsOf, False);
    end, EStoredOrderDispatched);
  Assert.IsTrue(FStore.CancelOrder(1, C) = crDispatched);
  Assert.IsFalse(C.Cancelled);
  Assert.AreEqual('2026-12-01', C.DispatchDate);
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.IsFalse(S.Cancelled);
  Assert.AreEqual('2026-12-01', S.DispatchDate);
  Assert.AreEqual(Int64(21000), S.OrderTotalCents);
  Assert.AreEqual(20, S.Lines[0].Quantity);
  { The store is free again: each refusal ended its transaction. }
  Assert.AreEqual(Int64(2), FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01'));
end;

procedure TSavedOrderLayerTests.OlderFileGainsTheDispatchTable;
var
  Path: string;
  First, Second: TOrderStore;
  Open: TOpenOrders;
begin
  { Review Focus 2: a release 10 file has no dispatched_orders; two programs open it. }
  Path := TempDbPath;
  try
    CreateReleaseTenFile(Path);
    First := TOrderStore.Create(Path);
    try
      Second := TOrderStore.Create(Path);
      try
        Open := Second.OpenOrders('C002', 0);
        Assert.AreEqual(Int64(21000), Open.CreditCents);
        Assert.AreEqual(0, Integer(Length(Open.DispatchedInvoices)));
      finally
        Second.Free;
      end;
      Open := First.OpenOrders('C002', 0);
      Assert.AreEqual(20, OpenQuantityOf(Open, 'P001'));
      Assert.AreEqual(0, Integer(Length(Open.DispatchedQuantities)));
    finally
      First.Free;
    end;
  finally
    DeleteDb(Path);
  end;
end;

procedure TSavedOrderLayerTests.UndatedOrderDispatchesOnAnyDate;
var
  Path: string;
  Store: TOrderStore;
  S: TStoredOrder;
  Msg: string;
  L: TArray<TListedOrder>;
begin
  Path := TempDbPath;
  try
    CreateReleaseTenFile(Path);
    Store := TOrderStore.Create(Path);
    try
      Assert.IsTrue(DispatchSavedOrder(Store, 1, FProducts, Day('2020-01-01'), S, Msg) =
        drDispatched);
      Assert.AreEqual('', S.OrderDate);
      Assert.AreEqual('2020-01-01', S.DispatchDate);
      Assert.IsTrue(Store.TryLoadOrder(1, S));
      Assert.AreEqual('', S.OrderDate);
      Assert.AreEqual('2020-01-01', S.DispatchDate);
      L := Store.ListOrders('C002');
      Assert.AreEqual(1, Integer(Length(L)));
      Assert.AreEqual('', L[0].OrderDate);
      Assert.AreEqual('2020-01-01', L[0].DispatchDate);
      Assert.AreEqual('2020-01-31',
        IsoDateText(Store.OpenOrders('C002', 0).DispatchedInvoices[0].DueDate));
    finally
      Store.Free;
    end;
  finally
    DeleteDb(Path);
  end;
end;

procedure TSavedOrderLayerTests.SecondStoreSeesTheFirstDispatch;
var
  Other: TOrderStore;
  S: TStoredOrder;
  Msg: string;
begin
  { Review Focus 1: two windows on one file; 40 then 30 of P001 with 60 in the warehouse. }
  FStore.SaveOrder('C002', 42000, OneLine('P001', 40), '2026-12-01');
  FStore.SaveOrder('C002', 31500, OneLine('P001', 30), '2026-12-01');
  Other := TOrderStore.Create(FPath);
  try
    Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, FAsOf, S, Msg) = drDispatched);
    Assert.IsTrue(DispatchSavedOrder(Other, 2, FProducts, FAsOf, S, Msg) = drNotEnoughStock);
    Assert.AreEqual('Not enough stock to dispatch order 2: P001 (30 ordered, 20 on hand).', Msg);
    Assert.IsTrue(Other.TryLoadOrder(2, S));
    Assert.AreEqual('', S.DispatchDate);
  finally
    Other.Free;
  end;
end;

procedure TSavedOrderLayerTests.CustomerWithDispatchesOwes;
var
  S: TStoredOrder;
  Msg: string;
begin
  Assert.AreEqual(Int64(0), BalanceOwedCents(CustomerWithDispatches(FStore, FCustomer)));
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.AreEqual(Int64(0), BalanceOwedCents(CustomerWithDispatches(FStore, FCustomer)));
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, FAsOf, S, Msg) = drDispatched);
  Assert.AreEqual(Int64(21000), BalanceOwedCents(CustomerWithDispatches(FStore, FCustomer)));
  Assert.AreEqual(Int64(0), BalanceOwedCents(CustomerWithDispatches(nil, FCustomer)));
  Assert.AreEqual(Int64(0), BalanceOwedCents(FCustomer));
end;

procedure TSavedOrderLayerTests.ResetClearsDispatches;
var
  S: TStoredOrder;
  Msg: string;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, FAsOf, S, Msg) = drDispatched);
  FStore.Reset;
  Assert.AreEqual(0, Integer(Length(FStore.OpenOrders('C002', 0).DispatchedInvoices)));
  Assert.AreEqual(Int64(1), FStore.SaveOrder('C002', 21000, OneLine('P001', 20), '2026-12-01'));
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual('', S.DispatchDate);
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
  FStore.SaveOrder('C002', 21000, L, '2026-12-01');
  SetLength(L, 3);
  L[0] := MakeLine('P001', 12);
  L[1] := MakeLine('P001', 8);
  L[2] := MakeLine('P003', 5);
  FStore.SaveOrder('C002', 30995, L, '2026-12-01');
  Assert.IsTrue(FStore.TryLoadOrder(2, S));
  Assert.AreEqual('{"orderId":2,"customerId":"C002","orderTotalCents":30995,' +
    '"cancelled":false,"dispatchDate":null,"lines":' +
    '[{"productId":"P001","quantity":12},{"productId":"P001","quantity":8},' +
    '{"productId":"P003","quantity":5}]}', StoredOrderToJson(S));
end;

procedure TSavedOrderJsonTests.CancelledStoredOrderJsonOs19;
var
  S: TStoredOrder;
begin
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '40'), FAsOf, False);
  Assert.IsTrue(FStore.CancelOrder(1, S) = crCancelled);
  Assert.AreEqual('{"orderId":1,"customerId":"C002","orderTotalCents":42000,"cancelled":true,' +
    '"dispatchDate":null,"lines":[{"productId":"P001","quantity":40}]}', StoredOrderToJson(S));
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual('{"orderId":1,"customerId":"C002","orderTotalCents":42000,"cancelled":true,' +
    '"dispatchDate":null,"lines":[{"productId":"P001","quantity":40}]}', StoredOrderToJson(S));
end;

procedure TSavedOrderJsonTests.UndatedListedOrderJsonWritesNullDate;
var
  L: TArray<TListedOrder>;
begin
  SetLength(L, 1);
  L[0] := Default(TListedOrder);
  L[0].OrderId := 5;
  L[0].OrderTotalCents := 25000;
  L[0].Lines := [MakeLine('P001', 20)];
  Assert.AreEqual('[{"orderId":5,"orderDate":null,"cancelled":false,"dispatchDate":null,' +
    '"orderTotalCents":25000,"lines":[{"productId":"P001","quantity":20}]}]',
    ListedOrdersToJson(L));
end;

procedure TSavedOrderJsonTests.DispatchedOrderJsonWritesTheDispatchDate;
var
  S: TStoredOrder;
  Msg: string;
begin
  { OS-31.2 and OS-38.5: dispatchDate follows cancelled; the read body has no orderDate. }
  SaveCheckedOrder(FStore, FCustomer, FProducts, Priced('P001', '20'), FAsOf, False);
  Assert.IsTrue(DispatchSavedOrder(FStore, 1, FProducts, FAsOf, S, Msg) = drDispatched);
  Assert.AreEqual('{"orderId":1,"customerId":"C002","orderTotalCents":21000,"cancelled":false,' +
    '"dispatchDate":"2026-12-01","lines":[{"productId":"P001","quantity":20}]}',
    StoredOrderToJson(S));
  Assert.IsTrue(FStore.TryLoadOrder(1, S));
  Assert.AreEqual('{"orderId":1,"customerId":"C002","orderTotalCents":21000,"cancelled":false,' +
    '"dispatchDate":"2026-12-01","lines":[{"productId":"P001","quantity":20}]}',
    StoredOrderToJson(S));
  Assert.AreEqual('[{"orderId":1,"orderDate":"2026-12-01","cancelled":false,' +
    '"dispatchDate":"2026-12-01","orderTotalCents":21000,' +
    '"lines":[{"productId":"P001","quantity":20}]}]',
    ListedOrdersToJson(FStore.ListOrders('C002')));
end;

initialization
  TDUnitX.RegisterTestFixture(TOrderStoreTests);
  TDUnitX.RegisterTestFixture(TOrderIdTests);
  TDUnitX.RegisterTestFixture(TSavedOrderLayerTests);
  TDUnitX.RegisterTestFixture(TSavedOrderJsonTests);

end.
