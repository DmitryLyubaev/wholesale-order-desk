unit CreditRulesTestCases;

interface

uses
  DUnitX.TestFramework,
  IsoDates,
  CreditRules,
  PricingRules;

type
  [TestFixture]
  TParseTests = class
  public
    [Test]
    [TestCase('2500', '2500|250000', '|')]
    [TestCase('2500.5', '2500.5|250050', '|')]
    [TestCase('2500.01', '2500.01|250001', '|')]
    [TestCase('0.01', '0.01|1', '|')]
    [TestCase('007.50', '007.50|750', '|')]
    [TestCase('999999999.99', '999999999.99|99999999999', '|')]
    procedure ValidTotals(const Text: string; ExpectedCents: Int64);

    [Test]
    [TestCase('empty', '', '|')]
    [TestCase('zero', '0', '|')]
    [TestCase('zero with decimals', '0.00', '|')]
    [TestCase('negative', '-5.00', '|')]
    [TestCase('plus sign', '+5', '|')]
    [TestCase('three decimals', '10.001', '|')]
    [TestCase('thousands separator', '1,000.00', '|')]
    [TestCase('leading space', ' 10.00', '|')]
    [TestCase('trailing space', '10.00 ', '|')]
    [TestCase('dollar sign', '$10', '|')]
    [TestCase('trailing point', '1.', '|')]
    [TestCase('leading point', '.5', '|')]
    [TestCase('exponent', '1e3', '|')]
    [TestCase('too large', '1000000000.00', '|')]
    [TestCase('letters', 'abc', '|')]
    procedure InvalidTotals(const Text: string);

    [Test]
    procedure FullWidthDigitsAreRejected;
  end;

  [TestFixture]
  TFormatTests = class
  public
    [Test]
    [TestCase('zero', '0|$0.00', '|')]
    [TestCase('one cent', '1|$0.01', '|')]
    [TestCase('fifty cents', '50|$0.50', '|')]
    [TestCase('2500 dollars', '250000|$2,500.00', '|')]
    [TestCase('million', '100000000|$1,000,000.00', '|')]
    [TestCase('max', '99999999999|$999,999,999.99', '|')]
    [TestCase('negative 200', '-20000|-$200.00', '|')]
    [TestCase('negative one cent', '-1|-$0.01', '|')]
    procedure Money(Cents: Int64; const Expected: string);
  end;

  [TestFixture]
  TIsoDateTests = class
  public
    [Test]
    [TestCase('plain', '2026-12-01')]
    [TestCase('leap 2028', '2028-02-29')]
    [TestCase('leap 2000', '2000-02-29')]
    [TestCase('min', '0001-01-01')]
    [TestCase('max', '9999-12-31')]
    procedure ValidDates(const Text: string);

    [Test]
    [TestCase('empty', '')]
    [TestCase('2027-02-29', '2027-02-29')]
    [TestCase('1900-02-29', '1900-02-29')]
    [TestCase('2026-02-30', '2026-02-30')]
    [TestCase('month 13', '2026-13-01')]
    [TestCase('month 00', '2026-00-10')]
    [TestCase('day 00', '2026-12-00')]
    [TestCase('year 0000', '0000-01-01')]
    [TestCase('short day', '2026-12-1')]
    [TestCase('slashes', '2026/12/01')]
    [TestCase('no separators', '20261201')]
    [TestCase('with time', '2026-12-01T00:00')]
    procedure InvalidDates(const Text: string);

    [Test]
    procedure SurroundingSpacesAreRejected;
    [Test]
    procedure FullWidthDigitsAreRejected;

    [Test]
    [TestCase('31 days', '2026-11-20|2026-12-21|31', '|')]
    [TestCase('30 days', '2026-11-20|2026-12-20|30', '|')]
    [TestCase('31 days b', '2026-11-10|2026-12-11|31', '|')]
    [TestCase('64 days', '2026-11-12|2027-01-15|64', '|')]
    [TestCase('61 days', '2026-10-01|2026-12-01|61', '|')]
    [TestCase('leap february', '2028-02-28|2028-03-01|2', '|')]
    [TestCase('plain february', '2027-02-28|2027-03-01|1', '|')]
    [TestCase('backwards', '2026-12-21|2026-11-20|-31', '|')]
    procedure DayDifferences(const FromText, ToText: string; Expected: Integer);
  end;

  [TestFixture]
  TOverdueTests = class
  public
    [Test]
    procedure C001OldestFirst;
    [Test]
    procedure C001AtThirtyDays;
    [Test]
    procedure C001PaidInvoiceIsNotOverdue;
    [Test]
    procedure TieOnDueDateAllocatesByIdAndReportsB;
    [Test]
    procedure CustomerInCreditHasNoOverdue;
    [Test]
    procedure NotYetDueIsNotOverdue;
    [Test]
    procedure CancelledInvoiceIsIgnored;
  end;

  [TestFixture]
  TBalanceTests = class
  public
    [Test]
    procedure C001BalanceOwed;
    [Test]
    procedure C001PendingPayments;
  end;

  [TestFixture]
  TCheckTests = class
  public
    [Test]
    procedure C001ExactlyAtLimitApproves;
    [Test]
    procedure C001OneCentOverHolds;
    [Test]
    procedure OverdueAndOverLimitGiveBothReasons;
    [Test]
    procedure DecisionStrings;
    [Test]
    procedure TypedTotalHasNoLines;
    [Test]
    procedure Cc48LinesPushOverAvailable;
    [Test]
    procedure TypedTotalJsonCarriesNullLines;
    [Test]
    procedure PricedJsonCarriesEveryLineField;
  end;

  [TestFixture]
  TOverLimitTests = class
  public
    [Test]
    procedure C006AlreadyOverLimit;
  end;

  [TestFixture]
  TQuantityTests = class
  public
    [Test]
    [TestCase('1', '1|1', '|')]
    [TestCase('9999', '9999|9999', '|')]
    [TestCase('010', '010|10', '|')]
    [TestCase('0001', '0001|1', '|')]
    procedure ValidQuantities(const Text: string; Expected: Integer);

    [Test]
    [TestCase('zero', '0', '|')]
    [TestCase('four zeros', '0000', '|')]
    [TestCase('negative', '-1', '|')]
    [TestCase('plus', '+1', '|')]
    [TestCase('decimal', '1.5', '|')]
    [TestCase('empty', '', '|')]
    [TestCase('leading space', ' 5', '|')]
    [TestCase('trailing space', '5 ', '|')]
    [TestCase('too large', '10000', '|')]
    [TestCase('five digits', '00001', '|')]
    [TestCase('exponent', '1e3', '|')]
    procedure InvalidQuantities(const Text: string);

    [Test]
    procedure FullWidthDigitsAreRejected;
    [Test]
    procedure ArabicIndicDigitIsRejected;
  end;

  [TestFixture]
  TPricingTests = class
  private
    FProducts: TArray<TProduct>;
    function Price(const Spec: array of string): TPricingResult;
    procedure CheckLine(const R: TPricingResult; Index: Integer; Quantity, Priced,
      BreakMin: Integer; UnitPrice, LineTotal: Int64);
  public
    [Setup]
    procedure Setup;
    [Test]
    procedure NineStaysAtBaseBreak;
    [Test]
    procedure TenReachesSecondBreak;
    [Test]
    procedure FiftyReachesThirdBreak;
    [Test]
    procedure SameProductLinesCombine;
    [Test]
    procedure InterleavedLinesKeepOrder;
    [Test]
    procedure LargestLineTotalFitsPastThirtyTwoBits;
    [Test]
    procedure CombinedQuantityOverLimitNamesSecondLine;
    [Test]
    procedure UnknownProductNamesFirstLine;
    [Test]
    procedure BadQuantityNamesFirstLine;
    [Test]
    procedure TotalExactlyAtLimitIsAllowed;
    [Test]
    procedure TotalOverLimitAcrossLinesIsRejected;
    [Test]
    procedure SingleLineOverLimitIsRejected;
  end;

  [TestFixture]
  TProductLoaderTests = class
  private
    function LoadError(const Json: string): string;
  public
    [Test]
    procedure LoadsSixProductsFromSharedFile;
    [Test]
    [TestCase('first break not 1', '{"products":[{"id":"PX","name":"n","availableQuantity":5,"breaks":[{"minQuantity":5,"unitPriceCents":100}]}]}|PX', '|')]
    [TestCase('not increasing', '{"products":[{"id":"PX","name":"n","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":100},{"minQuantity":10,"unitPriceCents":90},{"minQuantity":10,"unitPriceCents":80}]}]}|PX', '|')]
    [TestCase('min above 9999', '{"products":[{"id":"PX","name":"n","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":100},{"minQuantity":10000,"unitPriceCents":90}]}]}|PX', '|')]
    [TestCase('price zero', '{"products":[{"id":"PX","name":"n","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":0}]}]}|PX', '|')]
    [TestCase('price too large', '{"products":[{"id":"PX","name":"n","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":100000000000}]}]}|PX', '|')]
    [TestCase('price a string', '{"products":[{"id":"PX","name":"n","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":"1200"}]}]}|PX', '|')]
    [TestCase('duplicate id', '{"products":[{"id":"PX","name":"n","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":1}]},{"id":"PX","name":"m","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":1}]}]}|PX', '|')]
    [TestCase('empty name', '{"products":[{"id":"PX","name":"","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":1}]}]}|PX', '|')]
    [TestCase('empty breaks', '{"products":[{"id":"PX","name":"n","availableQuantity":5,"breaks":[]}]}|PX', '|')]
    [TestCase('missing breaks', '{"products":[{"id":"PX","name":"n","availableQuantity":5}]}|PX', '|')]
    [TestCase('empty id', '{"products":[{"id":"","name":"n","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":1}]}]}|#1', '|')]
    procedure BadCatalogueRaisesNamingProduct(const Json, Expected: string);
    [Test]
    [TestCase('stock missing', '{"products":[{"id":"PX","name":"n","breaks":[{"minQuantity":1,"unitPriceCents":1}]}]}|PX', '|')]
    [TestCase('stock negative', '{"products":[{"id":"PX","name":"n","availableQuantity":-1,"breaks":[{"minQuantity":1,"unitPriceCents":1}]}]}|PX', '|')]
    [TestCase('stock above 9999', '{"products":[{"id":"PX","name":"n","availableQuantity":10000,"breaks":[{"minQuantity":1,"unitPriceCents":1}]}]}|PX', '|')]
    [TestCase('stock a string', '{"products":[{"id":"PX","name":"n","availableQuantity":"4","breaks":[{"minQuantity":1,"unitPriceCents":1}]}]}|PX', '|')]
    [TestCase('stock a fraction', '{"products":[{"id":"PX","name":"n","availableQuantity":1.5,"breaks":[{"minQuantity":1,"unitPriceCents":1}]}]}|PX', '|')]
    procedure BadStockRaisesNamingProduct(const Json, Expected: string);
    [Test]
    procedure StockBoundsZeroAndNineNineNineNineLoad;
    [Test]
    procedure NotJsonRaises;
  end;

  [TestFixture]
  TStockTests = class
  private
    function Allocate(const Spec: array of string; out Shorts: string): string;
    function TextFor(const Customer: TCustomer; const AsOf: TIsoDate;
      const Spec: array of string): TCreditCheckResult;
  public
    [Test]
    [TestCase('exact stock', 'P001,60|60/0|', '|')]
    [TestCase('one over', 'P001,61|60/1|(P001,61,60)', '|')]
    [TestCase('split lines', 'P001,40,P001,21|40/0,20/1|(P001,61,60)', '|')]
    [TestCase('two halves', 'P001,30,P001,30|30/0,30/0|', '|')]
    [TestCase('later line starved', 'P001,60,P001,5|60/0,0/5|(P001,65,60)', '|')]
    [TestCase('interleaved', 'P001,31,P006,1,P001,30|31/0,0/1,29/1|(P001,61,60),(P006,1,0)', '|')]
    [TestCase('out of stock product', 'P006,2,P001,1,P006,3|0/2,1/0,0/3|(P006,5,0)', '|')]
    [TestCase('max stock', 'P003,9999|9999/0|', '|')]
    procedure AllocationTable(const Lines, ExpectedLines, ExpectedShorts: string);
    [Test]
    procedure TextShortOnly;
    [Test]
    procedure TextCreditThenStock;
    [Test]
    procedure TextAllThree;
    [Test]
    procedure TextStockOnlyKeepsPendingSentence;
    [Test]
    procedure TypedTotalNeverGetsStockReason;
    [Test]
    procedure PricesIgnoreStock;
  end;

  [TestFixture]
  TPartialTests = class
  private
    function Check(const CustomerId, AsOfText, Spec: string; AllowPartial: Boolean): TCreditCheckResult;
  public
    [Test]
    [TestCase('partial one short', 'C002|2026-12-01|P001,61|54000|900|approve||0|Approved: ships $540.00 now, within available credit of $3,000.00. $9.00 on back order.', '|')]
    [TestCase('no shortage', 'C002|2026-12-01|P001,60|54000|0|approve||0|Approved: order is within available credit of $3,000.00.', '|')]
    [TestCase('ice machine first', 'C002|2026-12-01|P006,2,P001,60|54000|360000|approve||0|Approved: ships $540.00 now, within available credit of $3,000.00. $3,600.00 on back order.', '|')]
    [TestCase('credit on shipment', 'C002|2026-12-01|P004,6|920000|460000|hold|EXCEEDS_AVAILABLE_CREDIT|620000|Held: the shipment exceeds available credit of $3,000.00 by $6,200.00. $4,600.00 on back order.', '|')]
    [TestCase('nothing ships', 'C002|2026-12-01|P006,1|0|180000|hold|INSUFFICIENT_STOCK|0|Held: not enough stock of P006 (1 ordered, 0 available).', '|')]
    [TestCase('overdue then credit', 'C006|2027-01-15|P001,61|54000|900|hold|OVERDUE_INVOICE,EXCEEDS_AVAILABLE_CREDIT|74000|Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $740.00. $9.00 on back order.', '|')]
    [TestCase('pending closes', 'C001|2026-12-01|P004,6|920000|460000|hold|EXCEEDS_AVAILABLE_CREDIT|670000|Held: the shipment exceeds available credit of $2,500.00 by $6,700.00. $4,600.00 on back order. $700.00 in pending payments not yet counted.', '|')]
    procedure PartialTable(const CustomerId, AsOfText, Spec, Ship, Back, Decision, Reasons,
      Shortfall, Text: string);
    [Test]
    procedure OverdueHoldWhenTheShipmentFits;
    [Test]
    procedure PartialOffKeepsReleaseFourText;
    [Test]
    procedure PartialOffHasNullAmounts;
    [Test]
    procedure TypedTotalLeavesAmountsNull;
    [Test]
    procedure JsonHasTwentyKeysInOrder;
    [Test]
    procedure JsonAmountsNullWhenNotPartial;
  end;

  [TestFixture]
  TAmendmentTests = class
  private
    function Check(const CustomerId, AsOfText, OriginalSpec, AmendedSpec: string;
      AllowPartial: Boolean): TCreditCheckResult;
  public
    [Test]
    [TestCase('row 1', 'C002|2026-12-01|P001,30|P001,20|off|31500|-10500|approve|AMENDMENT_REDUCES_ORDER||0|Approved: the amendment only reduces the order, from $315.00 to $210.00.', '|')]
    [TestCase('row 2', 'C002|2026-12-01|P001,20|P001,30|off|21000|10500|approve|WITHIN_AVAILABLE_CREDIT||0|Approved: order is within available credit of $3,000.00. The amendment adds $105.00.', '|')]
    [TestCase('row 3', 'C002|2026-12-01|P001,55|P001,48|off|49500|900|approve|WITHIN_AVAILABLE_CREDIT||0|Approved: order is within available credit of $3,000.00. The amendment adds $9.00.', '|')]
    [TestCase('row 4', 'C002|2026-12-01|P005,1,P002,26|P005,1,P002,24|off|552000|12800|hold|EXCEEDS_AVAILABLE_CREDIT|EXCEEDS_AVAILABLE_CREDIT|264800|Held: order exceeds available credit of $3,000.00 by $2,648.00. The amendment adds $128.00.', '|')]
    [TestCase('row 5', 'C002|2026-12-01|P005,2|P005,1|off|1000000|-500000|approve|AMENDMENT_REDUCES_ORDER||0|Approved: the amendment only reduces the order, from $10,000.00 to $5,000.00.', '|')]
    [TestCase('row 6', 'C006|2027-01-15|P001,30|P001,20|off|31500|-10500|approve|AMENDMENT_REDUCES_ORDER||0|Approved: the amendment only reduces the order, from $315.00 to $210.00.', '|')]
    [TestCase('row 7', 'C006|2027-01-15|P001,20|P001,30|off|21000|10500|hold|OVERDUE_INVOICE|OVERDUE_INVOICE,EXCEEDS_AVAILABLE_CREDIT|51500|' +
      'Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. ' +
      'It also exceeds available credit of -$200.00 by $515.00. The amendment adds $105.00.', '|')]
    [TestCase('row 8', 'C002|2026-12-01|P002,4|P003,3|off|11400|-5403|approve|WITHIN_AVAILABLE_CREDIT||0|Approved: order is within available credit of $3,000.00. The amendment takes off $54.03.', '|')]
    [TestCase('row 9', 'C002|2026-12-01|P001,20|P001,20|off|21000|0|approve|WITHIN_AVAILABLE_CREDIT||0|Approved: order is within available credit of $3,000.00. The amendment leaves the total unchanged.', '|')]
    [TestCase('row 10', 'C002|2026-12-01|P001,20,P003,5|P001,20|off|30995|-9995|approve|AMENDMENT_REDUCES_ORDER||0|Approved: the amendment only reduces the order, from $309.95 to $210.00.', '|')]
    [TestCase('row 11', 'C002|2026-12-01|P001,16,P001,14|P001,27|off|31500|-3150|approve|AMENDMENT_REDUCES_ORDER||0|Approved: the amendment only reduces the order, from $315.00 to $283.50.', '|')]
    [TestCase('row 12', 'C002|2026-12-01|P001,70|P001,61|on|63000|-8100|approve|AMENDMENT_REDUCES_ORDER||0|Approved: the amendment only reduces the order, from $630.00 to $549.00. $9.00 on back order.', '|')]
    [TestCase('row 13', 'C002|2026-12-01|P001,70|P001,61|off|63000|-8100|approve|AMENDMENT_REDUCES_ORDER||0|Approved: the amendment only reduces the order, from $630.00 to $549.00.', '|')]
    [TestCase('row 14', 'C002|2026-12-01|P001,30|P001,12,P001,8|off|31500|-10500|approve|AMENDMENT_REDUCES_ORDER||0|Approved: the amendment only reduces the order, from $315.00 to $210.00.', '|')]
    [TestCase('row 15', 'C001|2026-12-01|P005,1|P005,1,P003,5|off|500000|9995|hold|EXCEEDS_AVAILABLE_CREDIT|EXCEEDS_AVAILABLE_CREDIT|259995|Held: order exceeds available credit of $2,500.00 by $2,599.95. $700.00 in pending payments not yet counted. The amendment adds $99.95.', '|')]
    [TestCase('row 16', 'C001|2026-12-01|P005,2|P005,1|off|1000000|-500000|approve|AMENDMENT_REDUCES_ORDER||0|Approved: the amendment only reduces the order, from $10,000.00 to $5,000.00.', '|')]
    procedure AmendmentTable(const CustomerId, AsOfText, OriginalSpec, AmendedSpec, Partial,
      OriginalCents, DeltaCents, Decision, Code, Reasons, Shortfall, Text: string);
    [Test]
    procedure ReducingKeepsTheOverdueFields;
    [Test]
    procedure PartialReductionKeepsShipAndBackOrder;
    [Test]
    procedure PartialOffReductionKeepsLinesAndNullAmounts;
    [Test]
    procedure JsonHasTwentyKeysInOrderForAnAmendment;
    [Test]
    procedure CheckCreditLeavesTheAmendmentNull;
  end;

  [TestFixture]
  TLoaderTests = class
  private
    function WriteTempFile(const Text: string): string;
  public
    [Test]
    procedure LoadsSevenCustomersFromSharedFile;
    [Test]
    procedure UnknownInvoiceStatusRaises;
    [Test]
    procedure MissingDueDateRaisesNamingInvoice;
    [Test]
    procedure NotJsonRaises;
    [Test]
    procedure NegativeInvoiceAmountRaisesNamingInvoice;
    [Test]
    procedure NegativePaymentAmountRaisesNamingPayment;
  end;

implementation

uses
  System.SysUtils,
  System.IOUtils,
  OverdueRules,
  CustomerData,
  ProductData,
  CreditCheckJson,
  StockRules;

function D(Year, Month, Day: Integer): TIsoDate;
begin
  Result.Year := Year;
  Result.Month := Month;
  Result.Day := Day;
end;

function MakeInvoice(const Id: string; Cents: Int64; Status: TInvoiceStatus;
  const DueDate: TIsoDate): TInvoice;
begin
  Result.Id := Id;
  Result.AmountCents := Cents;
  Result.Status := Status;
  Result.DueDate := DueDate;
end;

function MakePayment(const Id: string; Cents: Int64; Status: TPaymentStatus): TPayment;
begin
  Result.Id := Id;
  Result.AmountCents := Cents;
  Result.Status := Status;
end;

function MakeC001: TCustomer;
begin
  Result.Id := 'C001';
  Result.Name := 'Harbour Foods';
  Result.CreditLimitCents := 500000;
  SetLength(Result.Invoices, 3);
  Result.Invoices[0] := MakeInvoice('INV-1001', 320000, isOpen, D(2026, 11, 20));
  Result.Invoices[1] := MakeInvoice('INV-1002', 80000, isOpen, D(2026, 11, 10));
  Result.Invoices[2] := MakeInvoice('INV-1003', 100000, isCancelled, D(2026, 11, 5));
  SetLength(Result.Payments, 2);
  Result.Payments[0] := MakePayment('PAY-2001', 150000, psCleared);
  Result.Payments[1] := MakePayment('PAY-2002', 70000, psPending);
end;

function MakeCustomer(const Invoices: array of TInvoice; const Payments: array of TPayment): TCustomer;
var
  I: Integer;
begin
  Result.Id := 'X';
  Result.Name := 'X';
  Result.CreditLimitCents := 0;
  SetLength(Result.Invoices, Length(Invoices));
  for I := 0 to High(Invoices) do
    Result.Invoices[I] := Invoices[I];
  SetLength(Result.Payments, Length(Payments));
  for I := 0 to High(Payments) do
    Result.Payments[I] := Payments[I];
end;

function MakeC006: TCustomer;
begin
  Result.Id := 'C006';
  Result.Name := 'Eastside Wholesale';
  Result.CreditLimitCents := 100000;
  SetLength(Result.Invoices, 2);
  Result.Invoices[0] := MakeInvoice('INV-6001', 70000, isOpen, D(2026, 11, 12));
  Result.Invoices[1] := MakeInvoice('INV-6002', 50000, isOpen, D(2026, 11, 28));
  SetLength(Result.Payments, 0);
end;

{ TParseTests }

procedure TParseTests.ValidTotals(const Text: string; ExpectedCents: Int64);
var
  Cents: Int64;
begin
  Assert.IsTrue(TryParseOrderTotal(Text, Cents), 'should parse: ' + Text);
  Assert.AreEqual(ExpectedCents, Cents);
end;

procedure TParseTests.InvalidTotals(const Text: string);
var
  Cents: Int64;
begin
  Assert.IsFalse(TryParseOrderTotal(Text, Cents), 'should reject: [' + Text + ']');
end;

procedure TParseTests.FullWidthDigitsAreRejected;
var
  Cents: Int64;
begin
  // U+FF11 U+FF10 '.00' (full-width "10.00")
  Assert.IsFalse(TryParseOrderTotal(#$FF11#$FF10'.00', Cents));
end;

{ TFormatTests }

procedure TFormatTests.Money(Cents: Int64; const Expected: string);
begin
  Assert.AreEqual(Expected, FormatMoney(Cents));
end;

{ TIsoDateTests }

procedure TIsoDateTests.ValidDates(const Text: string);
var
  Date: TIsoDate;
begin
  Assert.IsTrue(TryParseIsoDate(Text, Date), 'should parse: ' + Text);
  Assert.AreEqual(Text, Format('%.4d-%.2d-%.2d', [Date.Year, Date.Month, Date.Day]));
end;

procedure TIsoDateTests.InvalidDates(const Text: string);
var
  Date: TIsoDate;
begin
  Assert.IsFalse(TryParseIsoDate(Text, Date), 'should reject: [' + Text + ']');
end;

procedure TIsoDateTests.SurroundingSpacesAreRejected;
var
  Date: TIsoDate;
begin
  Assert.IsFalse(TryParseIsoDate(' 2026-12-01', Date));
  Assert.IsFalse(TryParseIsoDate('2026-12-01 ', Date));
end;

procedure TIsoDateTests.FullWidthDigitsAreRejected;
var
  Date: TIsoDate;
begin
  // U+FF12 U+FF10 U+FF12 U+FF16 '-12-01'
  Assert.IsFalse(TryParseIsoDate(#$FF12#$FF10#$FF12#$FF16'-12-01', Date));
end;

procedure TIsoDateTests.DayDifferences(const FromText, ToText: string; Expected: Integer);
var
  F, T: TIsoDate;
begin
  Assert.IsTrue(TryParseIsoDate(FromText, F));
  Assert.IsTrue(TryParseIsoDate(ToText, T));
  Assert.AreEqual(Int64(Expected), DayNumber(T) - DayNumber(F));
end;

{ TOverdueTests }

procedure TOverdueTests.C001OldestFirst;
var
  S: TOverdueSummary;
begin
  S := SummariseOverdue(MakeC001, D(2026, 12, 21));
  Assert.AreEqual(Int64(250000), S.OverdueCents);
  Assert.IsTrue(S.HasOldest);
  Assert.AreEqual('INV-1001', S.OldestInvoiceId);
  Assert.AreEqual(31, S.OldestDays);
end;

procedure TOverdueTests.C001AtThirtyDays;
var
  S: TOverdueSummary;
begin
  S := SummariseOverdue(MakeC001, D(2026, 12, 20));
  Assert.AreEqual(Int64(0), S.OverdueCents);
  Assert.IsFalse(S.HasOldest);
end;

procedure TOverdueTests.C001PaidInvoiceIsNotOverdue;
var
  S: TOverdueSummary;
begin
  S := SummariseOverdue(MakeC001, D(2026, 12, 11));
  Assert.AreEqual(Int64(0), S.OverdueCents);
  Assert.IsFalse(S.HasOldest);
end;

procedure TOverdueTests.TieOnDueDateAllocatesByIdAndReportsB;
var
  S: TOverdueSummary;
begin
  S := SummariseOverdue(MakeCustomer(
    [MakeInvoice('B', 100, isOpen, D(2026, 1, 1)), MakeInvoice('A', 100, isOpen, D(2026, 1, 1))],
    [MakePayment('P', 100, psCleared)]), D(2026, 12, 1));
  Assert.AreEqual(Int64(100), S.OverdueCents);
  Assert.IsTrue(S.HasOldest);
  Assert.AreEqual('B', S.OldestInvoiceId);
end;

procedure TOverdueTests.CustomerInCreditHasNoOverdue;
var
  S: TOverdueSummary;
begin
  S := SummariseOverdue(MakeCustomer([MakeInvoice('I', 100, isOpen, D(2026, 1, 1))],
    [MakePayment('P', 500, psCleared)]), D(2026, 12, 1));
  Assert.AreEqual(Int64(0), S.OverdueCents);
  Assert.IsFalse(S.HasOldest);
end;

procedure TOverdueTests.NotYetDueIsNotOverdue;
var
  S: TOverdueSummary;
begin
  S := SummariseOverdue(MakeCustomer([MakeInvoice('I', 100, isOpen, D(2026, 12, 15))], []),
    D(2026, 12, 1));
  Assert.AreEqual(Int64(0), S.OverdueCents);
  Assert.IsFalse(S.HasOldest);
end;

procedure TOverdueTests.CancelledInvoiceIsIgnored;
var
  S: TOverdueSummary;
begin
  S := SummariseOverdue(MakeCustomer([MakeInvoice('I', 100, isCancelled, D(2026, 1, 1))], []),
    D(2026, 12, 1));
  Assert.AreEqual(Int64(0), S.OverdueCents);
  Assert.IsFalse(S.HasOldest);
end;

{ TBalanceTests }

procedure TBalanceTests.C001BalanceOwed;
begin
  Assert.AreEqual(Int64(250000), BalanceOwedCents(MakeC001));
end;

procedure TBalanceTests.C001PendingPayments;
begin
  Assert.AreEqual(Int64(70000), PendingPaymentsCents(MakeC001));
end;

{ TCheckTests }

procedure TCheckTests.C001ExactlyAtLimitApproves;
var
  R: TCreditCheckResult;
begin
  R := CheckCredit(MakeC001, 250000, D(2026, 12, 1));
  Assert.AreEqual(Ord(dcApprove), Ord(R.Decision));
  Assert.AreEqual(Int64(0), R.ShortfallCents);
  Assert.AreEqual(Int64(250000), R.AvailableCreditCents);
  Assert.AreEqual('WITHIN_AVAILABLE_CREDIT', R.ReasonCode);
  Assert.AreEqual('Approved: order is within available credit of $2,500.00.', R.ReasonText);
  Assert.AreEqual('C001', R.CustomerId);
  Assert.AreEqual('Harbour Foods', R.CustomerName);
  Assert.AreEqual(Int64(500000), R.CreditLimitCents);
  Assert.AreEqual(Int64(250000), R.BalanceOwedCents);
  Assert.AreEqual(Int64(70000), R.PendingPaymentsCents);
  Assert.AreEqual(Int64(250000), R.OrderTotalCents);
  Assert.AreEqual(0, Length(R.HoldReasons));
  Assert.AreEqual(Int64(0), R.OverdueCents);
  Assert.IsFalse(R.HasOldestOverdue);
end;

procedure TCheckTests.C001OneCentOverHolds;
var
  R: TCreditCheckResult;
begin
  R := CheckCredit(MakeC001, 250001, D(2026, 12, 1));
  Assert.AreEqual(Ord(dcHold), Ord(R.Decision));
  Assert.AreEqual(Int64(1), R.ShortfallCents);
  Assert.AreEqual('EXCEEDS_AVAILABLE_CREDIT', R.ReasonCode);
  Assert.AreEqual('Held: order exceeds available credit of $2,500.00 by $0.01. ' +
    '$700.00 in pending payments not yet counted.', R.ReasonText);
  Assert.AreEqual(1, Length(R.HoldReasons));
  Assert.AreEqual('EXCEEDS_AVAILABLE_CREDIT', R.HoldReasons[0]);
end;

procedure TCheckTests.OverdueAndOverLimitGiveBothReasons;
var
  R: TCreditCheckResult;
begin
  R := CheckCredit(MakeC001, 300000, D(2026, 12, 21));
  Assert.AreEqual(Ord(dcHold), Ord(R.Decision));
  Assert.AreEqual(2, Length(R.HoldReasons));
  Assert.AreEqual('OVERDUE_INVOICE', R.HoldReasons[0]);
  Assert.AreEqual('EXCEEDS_AVAILABLE_CREDIT', R.HoldReasons[1]);
  Assert.AreEqual('OVERDUE_INVOICE', R.ReasonCode);
  Assert.AreEqual(Int64(50000), R.ShortfallCents);
  Assert.AreEqual(Int64(250000), R.OverdueCents);
  Assert.IsTrue(R.HasOldestOverdue);
  Assert.AreEqual('INV-1001', R.OldestOverdueInvoiceId);
  Assert.AreEqual(31, R.OldestOverdueDays);
  Assert.AreEqual('Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. ' +
    'It also exceeds available credit of $2,500.00 by $500.00. ' +
    '$700.00 in pending payments not yet counted.', R.ReasonText);
end;

procedure TOverLimitTests.C006AlreadyOverLimit;
var
  R: TCreditCheckResult;
begin
  R := CheckCredit(MakeC006, 1, D(2026, 12, 1));
  Assert.AreEqual(Int64(-20000), R.AvailableCreditCents);
  Assert.AreEqual(Ord(dcHold), Ord(R.Decision));
  Assert.AreEqual(Int64(20001), R.ShortfallCents);
  Assert.AreEqual('Held: order exceeds available credit of -$200.00 by $200.01.', R.ReasonText);
  Assert.AreEqual(1, Length(R.HoldReasons));
end;

procedure TCheckTests.DecisionStrings;
begin
  Assert.AreEqual('approve', DecisionToString(dcApprove));
  Assert.AreEqual('hold', DecisionToString(dcHold));
end;

function MakeProduct(const Id, Name: string; Available: Integer; const Mins: array of Integer;
  const Prices: array of Int64): TProduct;
var
  I: Integer;
begin
  Result.Id := Id;
  Result.Name := Name;
  Result.AvailableQuantity := Available;
  SetLength(Result.Breaks, Length(Mins));
  for I := 0 to High(Mins) do
  begin
    Result.Breaks[I].MinQuantity := Mins[I];
    Result.Breaks[I].UnitPriceCents := Prices[I];
  end;
end;

function MakeCatalogue: TArray<TProduct>;
begin
  SetLength(Result, 8);
  Result[0] := MakeProduct('P001', 'Crushed tomatoes, carton of 12', 60, [1, 10, 50], [1200, 1050, 900]);
  Result[1] := MakeProduct('P002', 'Basmati rice, 10 kg sack', 30, [1, 5, 25], [2850, 2700, 2000]);
  Result[2] := MakeProduct('P003', 'Paper napkins, case of 2000', 9999, [1], [1999]);
  Result[3] := MakeProduct('P004', 'Cool-room shelving unit', 4, [1, 5], [250000, 230000]);
  Result[4] := MakeProduct('P005', 'Walk-in cool room, prefabricated', 9999, [1], [500000]);
  Result[5] := MakeProduct('P006', 'Commercial ice machine', 0, [1], [180000]);
  Result[6] := MakeProduct('X', 'Limit product', 9999, [1], [99999999999]);
  Result[7] := MakeProduct('Y', 'One cent product', 9999, [1], [1]);
end;

function MakeInput(const ProductId, QuantityText: string): TOrderLineInput;
begin
  Result.ProductId := ProductId;
  Result.QuantityText := QuantityText;
end;

function MakeC002: TCustomer;
begin
  Result := MakeCustomer([], []);
  Result.Id := 'C002';
  Result.Name := 'Ridgeway Catering';
  Result.CreditLimitCents := 300000;
end;

procedure TQuantityTests.ValidQuantities(const Text: string; Expected: Integer);
var
  Q: Integer;
begin
  Assert.IsTrue(TryParseQuantity(Text, Q), 'expected valid: ' + Text);
  Assert.AreEqual(Expected, Q);
end;

procedure TQuantityTests.InvalidQuantities(const Text: string);
var
  Q: Integer;
begin
  Assert.IsFalse(TryParseQuantity(Text, Q), 'expected invalid: "' + Text + '"');
end;

procedure TQuantityTests.FullWidthDigitsAreRejected;
var
  Q: Integer;
begin
  Assert.IsFalse(TryParseQuantity(#$FF11#$FF10, Q));
end;

procedure TQuantityTests.ArabicIndicDigitIsRejected;
var
  Q: Integer;
begin
  Assert.IsFalse(TryParseQuantity(#$0663, Q));
end;

procedure TPricingTests.Setup;
begin
  FProducts := MakeCatalogue;
end;

function TPricingTests.Price(const Spec: array of string): TPricingResult;
var
  Lines: TArray<TOrderLineInput>;
  I: Integer;
begin
  SetLength(Lines, Length(Spec) div 2);
  for I := 0 to High(Lines) do
    Lines[I] := MakeInput(Spec[I * 2], Spec[I * 2 + 1]);
  Result := PriceOrder(FProducts, Lines);
end;

procedure TPricingTests.CheckLine(const R: TPricingResult; Index: Integer; Quantity, Priced,
  BreakMin: Integer; UnitPrice, LineTotal: Int64);
begin
  Assert.AreEqual(Quantity, R.Lines[Index].Quantity, 'quantity');
  Assert.AreEqual(Priced, R.Lines[Index].PricedQuantity, 'priced quantity');
  Assert.AreEqual(BreakMin, R.Lines[Index].BreakMinQuantity, 'break');
  Assert.AreEqual(UnitPrice, R.Lines[Index].UnitPriceCents, 'unit price');
  Assert.AreEqual(LineTotal, R.Lines[Index].LineTotalCents, 'line total');
end;

procedure TPricingTests.NineStaysAtBaseBreak;
var
  R: TPricingResult;
begin
  R := Price(['P001', '9']);
  Assert.AreEqual(Ord(peNone), Ord(R.Error));
  Assert.AreEqual(Int64(10800), R.OrderTotalCents);
  CheckLine(R, 0, 9, 9, 1, 1200, 10800);
end;

procedure TPricingTests.TenReachesSecondBreak;
var
  R: TPricingResult;
begin
  R := Price(['P001', '10']);
  Assert.AreEqual(Int64(10500), R.OrderTotalCents);
  CheckLine(R, 0, 10, 10, 10, 1050, 10500);
end;

procedure TPricingTests.FiftyReachesThirdBreak;
var
  R: TPricingResult;
begin
  R := Price(['P001', '50']);
  Assert.AreEqual(Int64(45000), R.OrderTotalCents);
  CheckLine(R, 0, 50, 50, 50, 900, 45000);
end;

procedure TPricingTests.SameProductLinesCombine;
var
  R: TPricingResult;
begin
  R := Price(['P001', '6', 'P001', '6']);
  Assert.AreEqual(Int64(12600), R.OrderTotalCents);
  CheckLine(R, 0, 6, 12, 10, 1050, 6300);
  CheckLine(R, 1, 6, 12, 10, 1050, 6300);
end;

procedure TPricingTests.InterleavedLinesKeepOrder;
var
  R: TPricingResult;
begin
  R := Price(['P002', '3', 'P001', '2', 'P002', '2']);
  Assert.AreEqual(Int64(15900), R.OrderTotalCents);
  Assert.AreEqual(3, Length(R.Lines));
  Assert.AreEqual('P002', R.Lines[0].ProductId);
  Assert.AreEqual('P001', R.Lines[1].ProductId);
  Assert.AreEqual('P002', R.Lines[2].ProductId);
  CheckLine(R, 0, 3, 5, 5, 2700, 8100);
  CheckLine(R, 1, 2, 2, 1, 1200, 2400);
  CheckLine(R, 2, 2, 5, 5, 2700, 5400);
end;

procedure TPricingTests.LargestLineTotalFitsPastThirtyTwoBits;
var
  R: TPricingResult;
begin
  R := Price(['P005', '9999']);
  Assert.AreEqual(Ord(peNone), Ord(R.Error));
  Assert.AreEqual(Int64(4999500000), R.OrderTotalCents);
end;

procedure TPricingTests.CombinedQuantityOverLimitNamesSecondLine;
var
  R: TPricingResult;
begin
  R := Price(['P003', '9999', 'P003', '1']);
  Assert.AreEqual(Ord(peInvalidQuantity), Ord(R.Error));
  Assert.AreEqual(2, R.ErrorLine);
end;

procedure TPricingTests.UnknownProductNamesFirstLine;
var
  R: TPricingResult;
begin
  R := Price(['P999', '1', 'P001', '0']);
  Assert.AreEqual(Ord(peUnknownProduct), Ord(R.Error));
  Assert.AreEqual(1, R.ErrorLine);
end;

procedure TPricingTests.BadQuantityNamesFirstLine;
var
  R: TPricingResult;
begin
  R := Price(['P999', 'abc']);
  Assert.AreEqual(Ord(peInvalidQuantity), Ord(R.Error));
  Assert.AreEqual(1, R.ErrorLine);
end;

procedure TPricingTests.TotalExactlyAtLimitIsAllowed;
var
  R: TPricingResult;
begin
  R := Price(['X', '1']);
  Assert.AreEqual(Ord(peNone), Ord(R.Error));
  Assert.AreEqual(Int64(99999999999), R.OrderTotalCents);
end;

procedure TPricingTests.TotalOverLimitAcrossLinesIsRejected;
var
  R: TPricingResult;
begin
  R := Price(['X', '1', 'Y', '1']);
  Assert.AreEqual(Ord(peOrderTotalTooLarge), Ord(R.Error));
  Assert.AreEqual(0, R.ErrorLine);
end;

procedure TPricingTests.SingleLineOverLimitIsRejected;
var
  R: TPricingResult;
begin
  R := Price(['X', '2']);
  Assert.AreEqual(Ord(peOrderTotalTooLarge), Ord(R.Error));
end;

function TProductLoaderTests.LoadError(const Json: string): string;
var
  Path: string;
begin
  Result := '';
  Path := TPath.GetTempFileName;
  try
    TFile.WriteAllText(Path, Json, TEncoding.UTF8);
    try
      LoadProducts(Path);
    except
      on E: EProductDataError do
        Result := E.Message;
    end;
  finally
    TFile.Delete(Path);
  end;
end;

procedure TProductLoaderTests.LoadsSixProductsFromSharedFile;
var
  Products: TArray<TProduct>;
begin
  Products := LoadProducts(ExtractFilePath(ParamStr(0)) + '..\..\data\products.json');
  Assert.AreEqual(6, Length(Products));
  Assert.AreEqual('P001', Products[0].Id);
  Assert.AreEqual(3, Length(Products[0].Breaks));
  Assert.AreEqual(Int64(1050), Products[0].Breaks[1].UnitPriceCents);
  Assert.AreEqual('P004', Products[3].Id);
  Assert.AreEqual(4, Products[3].AvailableQuantity);
  Assert.AreEqual('P006', Products[5].Id);
  Assert.AreEqual(0, Products[5].AvailableQuantity);
end;

procedure TProductLoaderTests.BadStockRaisesNamingProduct(const Json, Expected: string);
var
  Msg: string;
begin
  Msg := LoadError(Json);
  Assert.IsTrue(Msg <> '', 'expected a load error');
  Assert.IsTrue(Pos(Expected, Msg) > 0, 'expected message naming ' + Expected + ', got: ' + Msg);
end;

procedure TProductLoaderTests.StockBoundsZeroAndNineNineNineNineLoad;
var
  Path: string;
  Products: TArray<TProduct>;
begin
  Path := TPath.GetTempFileName;
  try
    TFile.WriteAllText(Path, '{"products":[' +
      '{"id":"PA","name":"a","availableQuantity":0,"breaks":[{"minQuantity":1,"unitPriceCents":1}]},' +
      '{"id":"PB","name":"b","availableQuantity":9999,"breaks":[{"minQuantity":1,"unitPriceCents":1}]}]}',
      TEncoding.UTF8);
    Products := LoadProducts(Path);
  finally
    TFile.Delete(Path);
  end;
  Assert.AreEqual(0, Products[0].AvailableQuantity);
  Assert.AreEqual(9999, Products[1].AvailableQuantity);
end;

procedure TProductLoaderTests.BadCatalogueRaisesNamingProduct(const Json, Expected: string);
var
  Msg: string;
begin
  Msg := LoadError(Json);
  Assert.IsTrue(Msg <> '', 'expected a load error');
  Assert.IsTrue(Pos(Expected, Msg) > 0, 'expected message naming ' + Expected + ', got: ' + Msg);
end;

procedure TProductLoaderTests.NotJsonRaises;
begin
  Assert.IsTrue(LoadError('not json') <> '');
end;

procedure TCheckTests.TypedTotalHasNoLines;
var
  R: TCreditCheckResult;
begin
  R := CheckCredit(MakeC001, 250000, D(2026, 12, 1));
  Assert.IsFalse(R.HasLines);
  Assert.AreEqual(0, Length(R.Lines));
end;

function Cc48Result: TCreditCheckResult;
var
  Priced: TPricingResult;
begin
  Priced := PriceOrder(MakeCatalogue, [MakeInput('P004', '1'), MakeInput('P002', '25'),
    MakeInput('P003', '1')]);
  Result := CheckPricedOrder(MakeC002, MakeCatalogue, Priced, D(2026, 12, 1));
end;

procedure TCheckTests.Cc48LinesPushOverAvailable;
var
  R: TCreditCheckResult;
begin
  R := Cc48Result;
  Assert.AreEqual(Ord(dcHold), Ord(R.Decision));
  Assert.AreEqual(Int64(301999), R.OrderTotalCents);
  Assert.AreEqual(Int64(1999), R.ShortfallCents);
  Assert.AreEqual('EXCEEDS_AVAILABLE_CREDIT', R.ReasonCode);
  Assert.AreEqual('Held: order exceeds available credit of $3,000.00 by $19.99.', R.ReasonText);
  Assert.IsTrue(R.HasLines);
  Assert.AreEqual(3, Length(R.Lines));
end;

procedure TCheckTests.TypedTotalJsonCarriesNullLines;
var
  Json: string;
begin
  Json := ResultToJson(CheckCredit(MakeC001, 250000, D(2026, 12, 1)));
  Assert.IsTrue(Pos('"lines":null', Json) > 0, Json);
end;

procedure TCheckTests.PricedJsonCarriesEveryLineField;
var
  Priced: TPricingResult;
  Json: string;
begin
  Priced := PriceOrder(MakeCatalogue, [MakeInput('P001', '6'), MakeInput('P001', '6')]);
  Json := ResultToJson(CheckPricedOrder(MakeC002, MakeCatalogue, Priced, D(2026, 12, 1)));
  Assert.IsTrue(Pos('"lines":[{"productId":"P001","productName":"Crushed tomatoes, carton of 12",' +
    '"quantity":6,"pricedQuantity":12,"unitPriceCents":1050,"breakMinQuantity":10,' +
    '"lineTotalCents":6300,"allocatedQuantity":6,"shortQuantity":0},{"productId":"P001"', Json) > 0, Json);
  Assert.IsTrue(Pos('"orderTotalCents":12600', Json) > 0, Json);
end;

{ TStockTests }

function Join(const Items: TArray<string>): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Items) do
  begin
    if I > 0 then
      Result := Result + ',';
    Result := Result + Items[I];
  end;
end;

function TStockTests.Allocate(const Spec: array of string; out Shorts: string): string;
var
  Inputs: TArray<TOrderLineInput>;
  Priced: TPricingResult;
  Products: TArray<TProduct>;
  Lines: TArray<TPricedLine>;
  Short: TArray<TStockShortage>;
  I: Integer;
begin
  Products := MakeCatalogue;
  SetLength(Inputs, Length(Spec) div 2);
  for I := 0 to High(Inputs) do
    Inputs[I] := MakeInput(Spec[I * 2], Spec[I * 2 + 1]);
  Priced := PriceOrder(Products, Inputs);
  Assert.AreEqual(Ord(peNone), Ord(Priced.Error));
  Lines := Priced.Lines;
  AllocateStock(Products, Lines);
  Result := '';
  for I := 0 to High(Lines) do
  begin
    if I > 0 then
      Result := Result + ',';
    Result := Result + IntToStr(Lines[I].AllocatedQuantity) + '/' + IntToStr(Lines[I].ShortQuantity);
  end;
  Short := StockShortages(Products, Lines);
  Shorts := '';
  for I := 0 to High(Short) do
  begin
    if I > 0 then
      Shorts := Shorts + ',';
    Shorts := Shorts + '(' + Short[I].ProductId + ',' + IntToStr(Short[I].OrderedQuantity) + ',' +
      IntToStr(Short[I].AvailableQuantity) + ')';
  end;
end;

procedure TStockTests.AllocationTable(const Lines, ExpectedLines, ExpectedShorts: string);
var
  Shorts: string;
begin
  Assert.AreEqual(ExpectedLines, Allocate(Lines.Split([',']), Shorts));
  Assert.AreEqual(ExpectedShorts, Shorts);
end;

function TStockTests.TextFor(const Customer: TCustomer; const AsOf: TIsoDate;
  const Spec: array of string): TCreditCheckResult;
var
  Inputs: TArray<TOrderLineInput>;
  Products: TArray<TProduct>;
  I: Integer;
begin
  Products := MakeCatalogue;
  SetLength(Inputs, Length(Spec) div 2);
  for I := 0 to High(Inputs) do
    Inputs[I] := MakeInput(Spec[I * 2], Spec[I * 2 + 1]);
  Result := CheckPricedOrder(Customer, Products, PriceOrder(Products, Inputs), AsOf);
end;

procedure TStockTests.TextShortOnly;
var
  R: TCreditCheckResult;
begin
  R := TextFor(MakeC002, D(2026, 12, 1), ['P001', '61']);
  Assert.AreEqual(Ord(dcHold), Ord(R.Decision));
  Assert.AreEqual('INSUFFICIENT_STOCK', Join(R.HoldReasons));
  Assert.AreEqual('INSUFFICIENT_STOCK', R.ReasonCode);
  Assert.AreEqual('Held: not enough stock of P001 (61 ordered, 60 available).', R.ReasonText);
  Assert.AreEqual(Int64(0), R.ShortfallCents);
end;

procedure TStockTests.TextCreditThenStock;
var
  R: TCreditCheckResult;
begin
  R := TextFor(MakeC002, D(2026, 12, 1), ['P004', '6']);
  Assert.AreEqual('EXCEEDS_AVAILABLE_CREDIT,INSUFFICIENT_STOCK', Join(R.HoldReasons));
  Assert.AreEqual('EXCEEDS_AVAILABLE_CREDIT', R.ReasonCode);
  Assert.AreEqual('Held: order exceeds available credit of $3,000.00 by $10,800.00. ' +
    'There is also not enough stock of P004 (6 ordered, 4 available).', R.ReasonText);
  Assert.AreEqual(Int64(1080000), R.ShortfallCents);
end;

procedure TStockTests.TextAllThree;
var
  R: TCreditCheckResult;
begin
  R := TextFor(MakeC006, D(2027, 1, 15), ['P006', '1']);
  Assert.AreEqual('OVERDUE_INVOICE,EXCEEDS_AVAILABLE_CREDIT,INSUFFICIENT_STOCK', Join(R.HoldReasons));
  Assert.AreEqual('OVERDUE_INVOICE', R.ReasonCode);
  Assert.AreEqual('Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. ' +
    'It also exceeds available credit of -$200.00 by $2,000.00. ' +
    'There is also not enough stock of P006 (1 ordered, 0 available).', R.ReasonText);
  Assert.AreEqual(Int64(200000), R.ShortfallCents);
end;

procedure TStockTests.TextStockOnlyKeepsPendingSentence;
var
  R: TCreditCheckResult;
begin
  R := TextFor(MakeC001, D(2026, 12, 1), ['P006', '1']);
  Assert.AreEqual('INSUFFICIENT_STOCK', Join(R.HoldReasons));
  Assert.AreEqual('INSUFFICIENT_STOCK', R.ReasonCode);
  Assert.AreEqual(Int64(0), R.ShortfallCents);
  Assert.AreEqual('Held: not enough stock of P006 (1 ordered, 0 available). ' +
    '$700.00 in pending payments not yet counted.', R.ReasonText);
end;

procedure TStockTests.TypedTotalNeverGetsStockReason;
var
  R: TCreditCheckResult;
begin
  R := CheckCredit(MakeC001, 250000, D(2026, 12, 1));
  Assert.AreEqual(0, Length(R.HoldReasons));
  Assert.AreEqual(Ord(dcApprove), Ord(R.Decision));
end;

procedure TStockTests.PricesIgnoreStock;
var
  R: TCreditCheckResult;
begin
  R := TextFor(MakeC002, D(2026, 12, 1), ['P001', '61']);
  Assert.AreEqual(Int64(61 * 900), R.OrderTotalCents);
  Assert.AreEqual(60, R.Lines[0].AllocatedQuantity);
  Assert.AreEqual(1, R.Lines[0].ShortQuantity);
  Assert.AreEqual(Int64(61 * 900), R.Lines[0].LineTotalCents);
end;

{ TPartialTests }

function TPartialTests.Check(const CustomerId, AsOfText, Spec: string;
  AllowPartial: Boolean): TCreditCheckResult;
var
  Customer: TCustomer;
  AsOf: TIsoDate;
  Parts: TArray<string>;
  Inputs: TArray<TOrderLineInput>;
  Products: TArray<TProduct>;
  I: Integer;
begin
  if CustomerId = 'C001' then
    Customer := MakeC001
  else if CustomerId = 'C006' then
    Customer := MakeC006
  else
    Customer := MakeC002;
  Assert.IsTrue(TryParseIsoDate(AsOfText, AsOf));
  Parts := Spec.Split([',']);
  SetLength(Inputs, Length(Parts) div 2);
  for I := 0 to High(Inputs) do
    Inputs[I] := MakeInput(Parts[I * 2], Parts[I * 2 + 1]);
  Products := MakeCatalogue;
  Result := CheckPricedOrder(Customer, Products, PriceOrder(Products, Inputs), AsOf, AllowPartial);
end;

procedure TPartialTests.PartialTable(const CustomerId, AsOfText, Spec, Ship, Back, Decision,
  Reasons, Shortfall, Text: string);
var
  R: TCreditCheckResult;
  Code: string;
begin
  R := Check(CustomerId, AsOfText, Spec, True);
  Assert.IsTrue(R.HasPartialTotals);
  Assert.AreEqual(StrToInt64(Ship), R.ShipTotalCents);
  Assert.AreEqual(StrToInt64(Back), R.BackOrderTotalCents);
  Assert.AreEqual(Decision, DecisionToString(R.Decision));
  Assert.AreEqual(Reasons, Join(R.HoldReasons));
  if Reasons = '' then
    Code := 'WITHIN_AVAILABLE_CREDIT'
  else
    Code := R.HoldReasons[0];
  Assert.AreEqual(Code, R.ReasonCode);
  Assert.AreEqual(StrToInt64(Shortfall), R.ShortfallCents);
  Assert.AreEqual(Text, R.ReasonText);
end;

procedure TPartialTests.OverdueHoldWhenTheShipmentFits;
var
  R: TCreditCheckResult;
begin
  R := Check('C001', '2026-12-21', 'P001,61', True);
  Assert.AreEqual(Ord(dcHold), Ord(R.Decision));
  Assert.AreEqual('OVERDUE_INVOICE', R.ReasonCode);
  Assert.AreEqual('OVERDUE_INVOICE', Join(R.HoldReasons));
  Assert.AreEqual(Int64(0), R.ShortfallCents);
  Assert.AreEqual(Int64(54000), R.ShipTotalCents);
  Assert.AreEqual(Int64(900), R.BackOrderTotalCents);
  Assert.AreEqual('Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. ' +
    '$9.00 on back order. $700.00 in pending payments not yet counted.', R.ReasonText);
end;

procedure TPartialTests.PartialOffKeepsReleaseFourText;
var
  R: TCreditCheckResult;
begin
  R := Check('C002', '2026-12-01', 'P006,2,P001,60', False);
  Assert.AreEqual('EXCEEDS_AVAILABLE_CREDIT,INSUFFICIENT_STOCK', Join(R.HoldReasons));
  Assert.AreEqual(Int64(114000), R.ShortfallCents);
  Assert.AreEqual('Held: order exceeds available credit of $3,000.00 by $1,140.00. ' +
    'There is also not enough stock of P006 (2 ordered, 0 available).', R.ReasonText);
end;

procedure TPartialTests.PartialOffHasNullAmounts;
var
  R: TCreditCheckResult;
begin
  R := Check('C002', '2026-12-01', 'P006,2,P001,60', False);
  Assert.IsFalse(R.HasPartialTotals);
end;

procedure TPartialTests.TypedTotalLeavesAmountsNull;
var
  R: TCreditCheckResult;
  Json: string;
begin
  R := CheckCredit(MakeC001, 250000, D(2026, 12, 1));
  Assert.IsFalse(R.HasPartialTotals);
  Json := ResultToJson(R);
  Assert.IsTrue(Pos('"shipTotalCents":null,"backOrderTotalCents":null,"originalTotalCents":null,' +
    '"amendmentDeltaCents":null}', Json) > 0, Json);
end;

procedure TPartialTests.JsonHasTwentyKeysInOrder;
const
  Keys: array[0..19] of string = ('customerId', 'customerName', 'creditLimitCents',
    'balanceOwedCents', 'pendingPaymentsCents', 'availableCreditCents', 'orderTotalCents',
    'decision', 'reasonCode', 'reasonText', 'shortfallCents', 'holdReasons', 'overdueCents',
    'oldestOverdueInvoiceId', 'oldestOverdueDays', 'lines', 'shipTotalCents', 'backOrderTotalCents', 'originalTotalCents',
    'amendmentDeltaCents');
var
  Json: string;
  Last, At, I: Integer;
begin
  Json := ResultToJson(Check('C002', '2026-12-01', 'P001,61', True));
  Last := 0;
  for I := 0 to High(Keys) do
  begin
    At := Pos('"' + Keys[I] + '":', Json);
    Assert.IsTrue(At > Last, 'key out of order: ' + Keys[I] + ' in ' + Json);
    Last := At;
  end;
  Assert.IsTrue(Pos('"shipTotalCents":54000,"backOrderTotalCents":900,"originalTotalCents":null,' +
    '"amendmentDeltaCents":null}', Json) > 0, Json);
end;

procedure TPartialTests.JsonAmountsNullWhenNotPartial;
var
  Json: string;
begin
  Json := ResultToJson(Check('C002', '2026-12-01', 'P001,61', False));
  Assert.IsTrue(Pos('"shipTotalCents":null,"backOrderTotalCents":null,"originalTotalCents":null,' +
    '"amendmentDeltaCents":null}', Json) > 0, Json);
end;

{ TAmendmentTests }

function TAmendmentTests.Check(const CustomerId, AsOfText, OriginalSpec, AmendedSpec: string;
  AllowPartial: Boolean): TCreditCheckResult;
var
  Customer: TCustomer;
  AsOf: TIsoDate;
  Products: TArray<TProduct>;

  function Priced(const Spec: string): TPricingResult;
  var
    Parts: TArray<string>;
    Inputs: TArray<TOrderLineInput>;
    I: Integer;
  begin
    Parts := Spec.Split([',']);
    SetLength(Inputs, Length(Parts) div 2);
    for I := 0 to High(Inputs) do
      Inputs[I] := MakeInput(Parts[I * 2], Parts[I * 2 + 1]);
    Result := PriceOrder(Products, Inputs);
  end;

begin
  if CustomerId = 'C001' then
    Customer := MakeC001
  else if CustomerId = 'C006' then
    Customer := MakeC006
  else
    Customer := MakeC002;
  Assert.IsTrue(TryParseIsoDate(AsOfText, AsOf));
  Products := MakeCatalogue;
  Result := CheckAmendedOrder(Customer, Products, Priced(AmendedSpec), Priced(OriginalSpec),
    AsOf, AllowPartial);
end;

procedure TAmendmentTests.AmendmentTable(const CustomerId, AsOfText, OriginalSpec, AmendedSpec,
  Partial, OriginalCents, DeltaCents, Decision, Code, Reasons, Shortfall, Text: string);
var
  R: TCreditCheckResult;
begin
  R := Check(CustomerId, AsOfText, OriginalSpec, AmendedSpec, Partial = 'on');
  Assert.IsTrue(R.HasAmendment);
  Assert.AreEqual(StrToInt64(OriginalCents), R.OriginalTotalCents);
  Assert.AreEqual(StrToInt64(DeltaCents), R.AmendmentDeltaCents);
  Assert.AreEqual(Decision, DecisionToString(R.Decision));
  Assert.AreEqual(Code, R.ReasonCode);
  Assert.AreEqual(Reasons, Join(R.HoldReasons));
  Assert.AreEqual(StrToInt64(Shortfall), R.ShortfallCents);
  Assert.AreEqual(Text, R.ReasonText);
end;

procedure TAmendmentTests.ReducingKeepsTheOverdueFields;
var
  R: TCreditCheckResult;
begin
  R := Check('C006', '2027-01-15', 'P001,30', 'P001,20', False);
  Assert.AreEqual(Int64(120000), R.OverdueCents);
  Assert.IsTrue(R.HasOldestOverdue);
  Assert.AreEqual('INV-6001', R.OldestOverdueInvoiceId);
  Assert.AreEqual(64, R.OldestOverdueDays);
end;

procedure TAmendmentTests.PartialReductionKeepsShipAndBackOrder;
var
  R: TCreditCheckResult;
begin
  R := Check('C002', '2026-12-01', 'P001,70', 'P001,61', True);
  Assert.IsTrue(R.HasPartialTotals);
  Assert.AreEqual(Int64(54000), R.ShipTotalCents);
  Assert.AreEqual(Int64(900), R.BackOrderTotalCents);
end;

procedure TAmendmentTests.PartialOffReductionKeepsLinesAndNullAmounts;
var
  R: TCreditCheckResult;
begin
  R := Check('C002', '2026-12-01', 'P001,70', 'P001,61', False);
  Assert.IsFalse(R.HasPartialTotals);
  Assert.IsTrue(R.HasLines);
  Assert.AreEqual(1, Length(R.Lines));
  Assert.AreEqual(60, R.Lines[0].AllocatedQuantity);
  Assert.AreEqual(1, R.Lines[0].ShortQuantity);
end;

procedure TAmendmentTests.JsonHasTwentyKeysInOrderForAnAmendment;
const
  Keys: array[0..19] of string = ('customerId', 'customerName', 'creditLimitCents',
    'balanceOwedCents', 'pendingPaymentsCents', 'availableCreditCents', 'orderTotalCents',
    'decision', 'reasonCode', 'reasonText', 'shortfallCents', 'holdReasons', 'overdueCents',
    'oldestOverdueInvoiceId', 'oldestOverdueDays', 'lines', 'shipTotalCents',
    'backOrderTotalCents', 'originalTotalCents', 'amendmentDeltaCents');
var
  Json: string;
  Last, At, I: Integer;
begin
  Json := ResultToJson(Check('C002', '2026-12-01', 'P001,30', 'P001,20', False));
  Last := 0;
  for I := 0 to High(Keys) do
  begin
    At := Pos('"' + Keys[I] + '":', Json);
    Assert.IsTrue(At > Last, 'key out of order: ' + Keys[I] + ' in ' + Json);
    Last := At;
  end;
  Assert.IsTrue(Pos('"shipTotalCents":null,"backOrderTotalCents":null,"originalTotalCents":31500,' +
    '"amendmentDeltaCents":-10500}', Json) > 0, Json);
end;

procedure TAmendmentTests.CheckCreditLeavesTheAmendmentNull;
begin
  Assert.IsFalse(CheckCredit(MakeC002, 100000, D(2026, 12, 1)).HasAmendment);
end;

function TLoaderTests.WriteTempFile(const Text: string): string;
begin
  Result := TPath.GetTempFileName;
  TFile.WriteAllText(Result, Text, TEncoding.UTF8);
end;

procedure TLoaderTests.LoadsSevenCustomersFromSharedFile;
var
  Customers: TArray<TCustomer>;
begin
  Customers := LoadCustomers(ExtractFilePath(ParamStr(0)) + '..\..\data\customers.json');
  Assert.AreEqual(7, Length(Customers));
  Assert.AreEqual('Copper Kettle Caf' + #$00E9, Customers[2].Name);
  Assert.AreEqual(Ord(isCancelled), Ord(Customers[0].Invoices[2].Status));
end;

procedure TLoaderTests.UnknownInvoiceStatusRaises;
var
  Path, Msg: string;
begin
  Path := WriteTempFile('{"customers":[{"id":"X","name":"X","creditLimitCents":0,' +
    '"invoices":[{"id":"I","amountCents":1,"status":"paid","dueDate":"2026-01-01"}],"payments":[]}]}');
  Msg := '';
  try
    try
      LoadCustomers(Path);
    except
      on E: ECustomerDataError do
        Msg := E.Message;
    end;
  finally
    TFile.Delete(Path);
  end;
  Assert.IsTrue(Pos('paid', Msg) > 0, 'expected ECustomerDataError mentioning paid, got: ' + Msg);
end;

procedure TLoaderTests.MissingDueDateRaisesNamingInvoice;
var
  Path, Msg: string;
begin
  Path := WriteTempFile('{"customers":[{"id":"X","name":"X","creditLimitCents":0,' +
    '"invoices":[{"id":"INV-NODUE","amountCents":1,"status":"open"}],"payments":[]}]}');
  Msg := '';
  try
    try
      LoadCustomers(Path);
    except
      on E: ECustomerDataError do
        Msg := E.Message;
    end;
  finally
    TFile.Delete(Path);
  end;
  Assert.IsTrue(Pos('INV-NODUE', Msg) > 0, 'expected message naming INV-NODUE, got: ' + Msg);
end;

procedure TLoaderTests.NotJsonRaises;
var
  Path: string;
begin
  Path := WriteTempFile('not json');
  try
    Assert.WillRaise(
      procedure
      begin
        LoadCustomers(Path);
      end,
      ECustomerDataError);
  finally
    TFile.Delete(Path);
  end;
end;

procedure TLoaderTests.NegativeInvoiceAmountRaisesNamingInvoice;
var
  Path, Msg: string;
begin
  Path := WriteTempFile('{"customers":[{"id":"X","name":"X","creditLimitCents":0,' +
    '"invoices":[{"id":"INV-NEG","amountCents":-1,"status":"open","dueDate":"2026-01-01"}],"payments":[]}]}');
  Msg := '';
  try
    try
      LoadCustomers(Path);
    except
      on E: ECustomerDataError do
        Msg := E.Message;
    end;
  finally
    TFile.Delete(Path);
  end;
  Assert.IsTrue(Pos('INV-NEG', Msg) > 0, 'expected message naming INV-NEG, got: ' + Msg);
end;

procedure TLoaderTests.NegativePaymentAmountRaisesNamingPayment;
var
  Path, Msg: string;
begin
  Path := WriteTempFile('{"customers":[{"id":"X","name":"X","creditLimitCents":0,' +
    '"invoices":[],"payments":[{"id":"PAY-NEG","amountCents":-1,"status":"cleared"}]}]}');
  Msg := '';
  try
    try
      LoadCustomers(Path);
    except
      on E: ECustomerDataError do
        Msg := E.Message;
    end;
  finally
    TFile.Delete(Path);
  end;
  Assert.IsTrue(Pos('PAY-NEG', Msg) > 0, 'expected message naming PAY-NEG, got: ' + Msg);
end;

initialization
  TDUnitX.RegisterTestFixture(TParseTests);
  TDUnitX.RegisterTestFixture(TFormatTests);
  TDUnitX.RegisterTestFixture(TIsoDateTests);
  TDUnitX.RegisterTestFixture(TOverdueTests);
  TDUnitX.RegisterTestFixture(TBalanceTests);
  TDUnitX.RegisterTestFixture(TCheckTests);
  TDUnitX.RegisterTestFixture(TOverLimitTests);
  TDUnitX.RegisterTestFixture(TLoaderTests);
  TDUnitX.RegisterTestFixture(TQuantityTests);
  TDUnitX.RegisterTestFixture(TPricingTests);
  TDUnitX.RegisterTestFixture(TProductLoaderTests);
  TDUnitX.RegisterTestFixture(TStockTests);
  TDUnitX.RegisterTestFixture(TPartialTests);
  TDUnitX.RegisterTestFixture(TAmendmentTests);

end.
