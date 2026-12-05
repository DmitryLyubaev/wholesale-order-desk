unit OpenOrderTests;

{ The credit rules with open orders counted (release 8), on the real data as of 2026-12-01.
  Expected bodies are the ones in spec/credit-check-cases.json and spec/order-scenarios.json. }

interface

uses
  DUnitX.TestFramework,
  IsoDates,
  CreditRules,
  PricingRules;

type
  [TestFixture]
  TOpenOrderRuleTests = class
  private
    FProducts: TArray<TProduct>;
    FAsOf: TIsoDate;
    function Customer(const Id: string): TCustomer;
    function Priced(const Spec: string): TPricingResult;
  public
    [Setup]
    procedure Setup;
    [Test]
    procedure NoOpenOrdersGivesCc01;
    [Test]
    procedure NoOpenOrdersGivesCc79;
    [Test]
    procedure TypedCheckCountsOpenCreditOs13;
    [Test]
    procedure OpenQuantityHoldsBackStockOs15;
    [Test]
    procedure NothingLeftAfterBackOrderOs22;
    [Test]
    procedure NegativeAvailableCreditIsFormatted;
    [Test]
    procedure PartialApproveNamesOpenCredit;
    [Test]
    procedure OverdueAlsoExceedsNamesOpenCredit;
    [Test]
    procedure AddDaysCrossesMonthAndYear;
    [Test]
    procedure DispatchedInvoiceJoinsTheBalance;
    [Test]
    procedure DispatchedInvoiceFallsOverdueAt31Days;
    [Test]
    procedure CheckBeforeTheDispatchStillCountsTheInvoice;
    [Test]
    procedure DispatchedInvoicesArePaidOldestFirst;
    [Test]
    procedure DispatchedQuantityHasLeftTheStock;
    [Test]
    procedure DispatchedInvoiceCountsInAPricedAndAnAmendedCheck;
  end;

implementation

uses
  System.SysUtils,
  CustomerData,
  ProductData,
  CreditCheckJson;

function DataPath(const Name: string): string;
begin
  Result := ExtractFilePath(ParamStr(0)) + '..\..\data\' + Name;
end;

function Open(CreditCents: Int64; const ProductId: string; Quantity: Integer): TOpenOrders;
begin
  Result.CreditCents := CreditCents;
  SetLength(Result.Quantities, 0);
  if ProductId <> '' then
  begin
    SetLength(Result.Quantities, 1);
    Result.Quantities[0].ProductId := ProductId;
    Result.Quantities[0].Quantity := Quantity;
  end;
end;

/// No open orders; one dispatched order of the checked customer as the invoice Id, due DueText.
function Dispatched(const Id: string; AmountCents: Int64; const DueText: string): TOpenOrders;
begin
  Result := NoOpenOrders;
  SetLength(Result.DispatchedInvoices, 1);
  Result.DispatchedInvoices[0].Id := Id;
  Result.DispatchedInvoices[0].AmountCents := AmountCents;
  Result.DispatchedInvoices[0].Status := isOpen;
  Assert.IsTrue(TryParseIsoDate(DueText, Result.DispatchedInvoices[0].DueDate));
end;

function Day(const Text: string): TIsoDate;
begin
  Assert.IsTrue(TryParseIsoDate(Text, Result));
end;

{ TOpenOrderRuleTests }

procedure TOpenOrderRuleTests.Setup;
begin
  FProducts := LoadProducts(DataPath('products.json'));
  Assert.IsTrue(TryParseIsoDate('2026-12-01', FAsOf));
end;

function TOpenOrderRuleTests.Customer(const Id: string): TCustomer;
begin
  Assert.IsTrue(TryFindCustomer(LoadCustomers(DataPath('customers.json')), Id, Result));
end;

/// 'P006,2,P001,60': product and quantity pairs.
function TOpenOrderRuleTests.Priced(const Spec: string): TPricingResult;
var
  Parts: TArray<string>;
  Inputs: TArray<TOrderLineInput>;
  I: Integer;
begin
  Parts := Spec.Split([',']);
  SetLength(Inputs, Length(Parts) div 2);
  for I := 0 to High(Inputs) do
  begin
    Inputs[I].ProductId := Parts[I * 2];
    Inputs[I].QuantityText := Parts[I * 2 + 1];
  end;
  Result := PriceOrder(FProducts, Inputs);
  Assert.IsTrue(Result.Error = peNone);
end;

procedure TOpenOrderRuleTests.NoOpenOrdersGivesCc01;
begin
  Assert.AreEqual('{"customerId":"C001","customerName":"Harbour Foods",' +
    '"creditLimitCents":500000,"balanceOwedCents":250000,"pendingPaymentsCents":70000,' +
    '"availableCreditCents":250000,"orderTotalCents":100000,"decision":"approve",' +
    '"reasonCode":"WITHIN_AVAILABLE_CREDIT",' +
    '"reasonText":"Approved: order is within available credit of $2,500.00.",' +
    '"shortfallCents":0,"holdReasons":[],"overdueCents":0,"oldestOverdueInvoiceId":null,' +
    '"oldestOverdueDays":null,"lines":null,"shipTotalCents":null,"backOrderTotalCents":null,' +
    '"originalTotalCents":null,"amendmentDeltaCents":null}',
    ResultToJson(CheckCredit(Customer('C001'), 100000, FAsOf, NoOpenOrders)));
end;

procedure TOpenOrderRuleTests.NoOpenOrdersGivesCc79;
begin
  Assert.AreEqual('{"customerId":"C002","customerName":"Ridgeway Catering",' +
    '"creditLimitCents":300000,"balanceOwedCents":0,"pendingPaymentsCents":0,' +
    '"availableCreditCents":300000,"orderTotalCents":414000,"decision":"approve",' +
    '"reasonCode":"WITHIN_AVAILABLE_CREDIT","reasonText":"Approved: ships $540.00 now, ' +
    'within available credit of $3,000.00. $3,600.00 on back order.","shortfallCents":0,' +
    '"holdReasons":[],"overdueCents":0,"oldestOverdueInvoiceId":null,"oldestOverdueDays":null,' +
    '"lines":[{"productId":"P006","productName":"Commercial ice machine","quantity":2,' +
    '"pricedQuantity":2,"unitPriceCents":180000,"breakMinQuantity":1,"lineTotalCents":360000,' +
    '"allocatedQuantity":0,"shortQuantity":2},{"productId":"P001",' +
    '"productName":"Crushed tomatoes, carton of 12","quantity":60,"pricedQuantity":60,' +
    '"unitPriceCents":900,"breakMinQuantity":50,"lineTotalCents":54000,' +
    '"allocatedQuantity":60,"shortQuantity":0}],"shipTotalCents":54000,' +
    '"backOrderTotalCents":360000,"originalTotalCents":null,"amendmentDeltaCents":null}',
    ResultToJson(CheckPricedOrder(Customer('C002'), FProducts, Priced('P006,2,P001,60'), FAsOf,
      True, NoOpenOrders)));
end;

procedure TOpenOrderRuleTests.TypedCheckCountsOpenCreditOs13;
var
  R: TCreditCheckResult;
begin
  { OS-13.2: order 1 (P001 x 20, $210.00) is open; a typed total has no lines, so only the
    credit counts. }
  R := CheckCredit(Customer('C002'), 280000, FAsOf, Open(21000, 'P001', 20));
  Assert.AreEqual(Int64(279000), R.AvailableCreditCents);
  Assert.AreEqual(Int64(1000), R.ShortfallCents);
  Assert.AreEqual('Held: order exceeds available credit of $2,790.00 ($210.00 on open orders) ' +
    'by $10.00.', R.ReasonText);
  Assert.AreEqual('{"customerId":"C002","customerName":"Ridgeway Catering",' +
    '"creditLimitCents":300000,"balanceOwedCents":0,"pendingPaymentsCents":0,' +
    '"availableCreditCents":279000,"orderTotalCents":280000,"decision":"hold",' +
    '"reasonCode":"EXCEEDS_AVAILABLE_CREDIT","reasonText":"Held: order exceeds available ' +
    'credit of $2,790.00 ($210.00 on open orders) by $10.00.","shortfallCents":1000,' +
    '"holdReasons":["EXCEEDS_AVAILABLE_CREDIT"],"overdueCents":0,' +
    '"oldestOverdueInvoiceId":null,"oldestOverdueDays":null,"lines":null,' +
    '"shipTotalCents":null,"backOrderTotalCents":null,"originalTotalCents":null,' +
    '"amendmentDeltaCents":null}', ResultToJson(R));
end;

procedure TOpenOrderRuleTests.OpenQuantityHoldsBackStockOs15;
var
  R: TCreditCheckResult;
begin
  { OS-15.2: order 1 (P001 x 40, $420.00) is open; P001 has 60 in the catalogue. }
  R := CheckPricedOrder(Customer('C002'), FProducts, Priced('P001,21'), FAsOf, False,
    Open(42000, 'P001', 40));
  Assert.AreEqual(20, R.Lines[0].AllocatedQuantity);
  Assert.AreEqual(1, R.Lines[0].ShortQuantity);
  Assert.AreEqual('Held: not enough stock of P001 (21 ordered, 20 available, ' +
    '40 on open orders).', R.ReasonText);
  Assert.AreEqual('{"customerId":"C002","customerName":"Ridgeway Catering",' +
    '"creditLimitCents":300000,"balanceOwedCents":0,"pendingPaymentsCents":0,' +
    '"availableCreditCents":258000,"orderTotalCents":22050,"decision":"hold",' +
    '"reasonCode":"INSUFFICIENT_STOCK","reasonText":"Held: not enough stock of P001 ' +
    '(21 ordered, 20 available, 40 on open orders).","shortfallCents":0,' +
    '"holdReasons":["INSUFFICIENT_STOCK"],"overdueCents":0,"oldestOverdueInvoiceId":null,' +
    '"oldestOverdueDays":null,"lines":[{"productId":"P001",' +
    '"productName":"Crushed tomatoes, carton of 12","quantity":21,"pricedQuantity":21,' +
    '"unitPriceCents":1050,"breakMinQuantity":10,"lineTotalCents":22050,' +
    '"allocatedQuantity":20,"shortQuantity":1}],"shipTotalCents":null,' +
    '"backOrderTotalCents":null,"originalTotalCents":null,"amendmentDeltaCents":null}',
    ResultToJson(R));
end;

procedure TOpenOrderRuleTests.NothingLeftAfterBackOrderOs22;
var
  R: TCreditCheckResult;
begin
  { OS-22.2: order 1 (P001 x 61, $549.00, one on back order) is open; 61 is more than the
    catalogue's 60, so none is available. }
  R := CheckPricedOrder(Customer('C002'), FProducts, Priced('P001,1'), FAsOf, False,
    Open(54900, 'P001', 61));
  Assert.AreEqual(Int64(245100), R.AvailableCreditCents);
  Assert.AreEqual(0, R.Lines[0].AllocatedQuantity);
  Assert.AreEqual(1, R.Lines[0].ShortQuantity);
  Assert.AreEqual('Held: not enough stock of P001 (1 ordered, 0 available, ' +
    '61 on open orders).', R.ReasonText);
end;

procedure TOpenOrderRuleTests.NegativeAvailableCreditIsFormatted;
var
  R: TCreditCheckResult;
begin
  R := CheckCredit(Customer('C002'), 10000, FAsOf, Open(310000, '', 0));
  Assert.AreEqual(Int64(-10000), R.AvailableCreditCents);
  Assert.AreEqual(Int64(20000), R.ShortfallCents);
  Assert.AreEqual('Held: order exceeds available credit of -$100.00 ($3,100.00 on open orders) ' +
    'by $200.00.', R.ReasonText);
end;

procedure TOpenOrderRuleTests.PartialApproveNamesOpenCredit;
var
  R: TCreditCheckResult;
begin
  R := CheckPricedOrder(Customer('C002'), FProducts, Priced('P006,2,P001,60'), FAsOf, True,
    Open(10000, '', 0));
  Assert.AreEqual(Int64(290000), R.AvailableCreditCents);
  Assert.AreEqual('Approved: ships $540.00 now, within available credit of $2,900.00 ' +
    '($100.00 on open orders). $3,600.00 on back order.', R.ReasonText);
end;

procedure TOpenOrderRuleTests.OverdueAlsoExceedsNamesOpenCredit;
var
  AsOf: TIsoDate;
  R: TCreditCheckResult;
begin
  Assert.IsTrue(TryParseIsoDate('2026-12-21', AsOf));
  R := CheckCredit(Customer('C001'), 100000, AsOf, Open(200000, '', 0));
  Assert.AreEqual(Int64(50000), R.AvailableCreditCents);
  Assert.AreEqual('Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. ' +
    'It also exceeds available credit of $500.00 ($2,000.00 on open orders) by $500.00. ' +
    '$700.00 in pending payments not yet counted.', R.ReasonText);
end;

procedure TOpenOrderRuleTests.AddDaysCrossesMonthAndYear;
begin
  Assert.AreEqual('2026-12-31', IsoDateText(AddDays(Day('2026-12-01'), 30)));
  Assert.AreEqual('2027-01-30', IsoDateText(AddDays(Day('2026-12-31'), 30)));
  Assert.AreEqual('2028-03-16', IsoDateText(AddDays(Day('2028-02-15'), 30)));
end;

procedure TOpenOrderRuleTests.DispatchedInvoiceJoinsTheBalance;
var
  R: TCreditCheckResult;
begin
  { OS-31.3: order 1 (P001 x 20, $210.00) was dispatched on 2026-12-01; it is owed, not open. }
  R := CheckCredit(Customer('C002'), 280000, FAsOf, Dispatched('ORD-1', 21000, '2026-12-31'));
  Assert.AreEqual(Int64(21000), R.BalanceOwedCents);
  Assert.AreEqual(Int64(279000), R.AvailableCreditCents);
  Assert.AreEqual(Int64(1000), R.ShortfallCents);
  Assert.AreEqual('Held: order exceeds available credit of $2,790.00 by $10.00.', R.ReasonText);
end;

procedure TOpenOrderRuleTests.DispatchedInvoiceFallsOverdueAt31Days;
var
  R: TCreditCheckResult;
begin
  { OS-33.3 and OS-33.4: due 2026-12-31, overdue only when more than 30 days past due. }
  R := CheckCredit(Customer('C002'), 10000, Day('2027-01-30'),
    Dispatched('ORD-1', 21000, '2026-12-31'));
  Assert.IsTrue(R.Decision = dcApprove);
  Assert.AreEqual(Int64(279000), R.AvailableCreditCents);
  Assert.AreEqual('Approved: order is within available credit of $2,790.00.', R.ReasonText);
  R := CheckCredit(Customer('C002'), 10000, Day('2027-01-31'),
    Dispatched('ORD-1', 21000, '2026-12-31'));
  Assert.IsTrue(R.Decision = dcHold);
  Assert.AreEqual('OVERDUE_INVOICE', R.ReasonCode);
  Assert.AreEqual(Int64(21000), R.OverdueCents);
  Assert.AreEqual('ORD-1', R.OldestOverdueInvoiceId);
  Assert.AreEqual(31, R.OldestOverdueDays);
  Assert.AreEqual('Held: $210.00 overdue; oldest unpaid invoice ORD-1 is 31 days past due.',
    R.ReasonText);
end;

procedure TOpenOrderRuleTests.CheckBeforeTheDispatchStillCountsTheInvoice;
var
  R: TCreditCheckResult;
begin
  { Review Focus 3: a check dated before the dispatch still owes the invoice; it is not overdue. }
  R := CheckCredit(Customer('C002'), 10000, Day('2026-11-20'),
    Dispatched('ORD-1', 21000, '2026-12-31'));
  Assert.AreEqual(Int64(21000), R.BalanceOwedCents);
  Assert.AreEqual(Int64(0), R.OverdueCents);
  Assert.IsFalse(R.HasOldestOverdue);
  Assert.IsTrue(R.Decision = dcApprove);
  Assert.AreEqual('Approved: order is within available credit of $2,790.00.', R.ReasonText);
end;

procedure TOpenOrderRuleTests.DispatchedInvoicesArePaidOldestFirst;
var
  R: TCreditCheckResult;
begin
  { OS-34.3: C004's $800.00 cleared pays INV-4001 ($500.00, due 2026-11-15) first, then $300.00
    of ORD-1 ($420.00, due 2026-12-31), which leaves $120.00 of ORD-1 overdue. }
  R := CheckCredit(Customer('C004'), 10000, Day('2027-01-31'),
    Dispatched('ORD-1', 42000, '2026-12-31'));
  Assert.AreEqual(Int64(12000), R.BalanceOwedCents);
  Assert.AreEqual(Int64(188000), R.AvailableCreditCents);
  Assert.AreEqual(Int64(12000), R.OverdueCents);
  Assert.AreEqual('ORD-1', R.OldestOverdueInvoiceId);
  Assert.AreEqual(31, R.OldestOverdueDays);
  Assert.AreEqual('Held: $120.00 overdue; oldest unpaid invoice ORD-1 is 31 days past due.',
    R.ReasonText);
end;

procedure TOpenOrderRuleTests.DispatchedQuantityHasLeftTheStock;
var
  Open: TOpenOrders;
  R: TCreditCheckResult;
begin
  { OS-32.3: 40 of P001 were dispatched (owed $420.00); nothing is open, so the shortage text
    has no open-orders note. }
  Open := Dispatched('ORD-1', 42000, '2026-12-31');
  SetLength(Open.DispatchedQuantities, 1);
  Open.DispatchedQuantities[0].ProductId := 'P001';
  Open.DispatchedQuantities[0].Quantity := 40;
  R := CheckPricedOrder(Customer('C002'), FProducts, Priced('P001,21'), FAsOf, False, Open);
  Assert.AreEqual(Int64(258000), R.AvailableCreditCents);
  Assert.AreEqual(20, R.Lines[0].AllocatedQuantity);
  Assert.AreEqual(1, R.Lines[0].ShortQuantity);
  Assert.AreEqual('Held: not enough stock of P001 (21 ordered, 20 available).', R.ReasonText);
  { Dispatched and open quantities are both taken off; only the open ones are named. }
  SetLength(Open.Quantities, 1);
  Open.Quantities[0].ProductId := 'P001';
  Open.Quantities[0].Quantity := 15;
  R := CheckPricedOrder(Customer('C002'), FProducts, Priced('P001,6'), FAsOf, False, Open);
  Assert.AreEqual(5, R.Lines[0].AllocatedQuantity);
  Assert.AreEqual('Held: not enough stock of P001 (6 ordered, 5 available, 15 on open orders).',
    R.ReasonText);
end;

procedure TOpenOrderRuleTests.DispatchedInvoiceCountsInAPricedAndAnAmendedCheck;
var
  R: TCreditCheckResult;
begin
  { The invoice is added once, whichever check runs. }
  R := CheckPricedOrder(Customer('C002'), FProducts, Priced('P001,20'), FAsOf, False,
    Dispatched('ORD-1', 21000, '2026-12-31'));
  Assert.AreEqual(Int64(21000), R.BalanceOwedCents);
  Assert.AreEqual(Int64(279000), R.AvailableCreditCents);
  R := CheckAmendedOrder(Customer('C002'), FProducts, Priced('P001,25'), Priced('P001,20'),
    FAsOf, False, Dispatched('ORD-1', 21000, '2026-12-31'));
  Assert.AreEqual(Int64(21000), R.BalanceOwedCents);
  Assert.AreEqual(Int64(279000), R.AvailableCreditCents);
end;

initialization
  TDUnitX.RegisterTestFixture(TOpenOrderRuleTests);

end.
