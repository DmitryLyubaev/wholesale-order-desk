unit CreditRulesTestCases;

interface

uses
  DUnitX.TestFramework,
  CreditRules;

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
    procedure DecisionStrings;
  end;

  [TestFixture]
  TOverLimitTests = class
  public
    [Test]
    procedure C006AlreadyOverLimit;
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
    procedure NotJsonRaises;
  end;

implementation

uses
  System.SysUtils,
  System.IOUtils,
  CustomerData;

function MakeInvoice(const Id: string; Cents: Int64; Status: TInvoiceStatus): TInvoice;
begin
  Result.Id := Id;
  Result.AmountCents := Cents;
  Result.Status := Status;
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
  Result.Invoices[0] := MakeInvoice('INV-1001', 320000, isOpen);
  Result.Invoices[1] := MakeInvoice('INV-1002', 80000, isOpen);
  Result.Invoices[2] := MakeInvoice('INV-1003', 100000, isCancelled);
  SetLength(Result.Payments, 2);
  Result.Payments[0] := MakePayment('PAY-2001', 150000, psCleared);
  Result.Payments[1] := MakePayment('PAY-2002', 70000, psPending);
end;

function MakeC006: TCustomer;
begin
  Result.Id := 'C006';
  Result.Name := 'Eastside Wholesale';
  Result.CreditLimitCents := 100000;
  SetLength(Result.Invoices, 2);
  Result.Invoices[0] := MakeInvoice('INV-6001', 70000, isOpen);
  Result.Invoices[1] := MakeInvoice('INV-6002', 50000, isOpen);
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
  R := CheckCredit(MakeC001, 250000);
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
end;

procedure TCheckTests.C001OneCentOverHolds;
var
  R: TCreditCheckResult;
begin
  R := CheckCredit(MakeC001, 250001);
  Assert.AreEqual(Ord(dcHold), Ord(R.Decision));
  Assert.AreEqual(Int64(1), R.ShortfallCents);
  Assert.AreEqual('EXCEEDS_AVAILABLE_CREDIT', R.ReasonCode);
  Assert.AreEqual('Held: order exceeds available credit of $2,500.00 by $0.01. ' +
    '$700.00 in pending payments not yet counted.', R.ReasonText);
end;

procedure TOverLimitTests.C006AlreadyOverLimit;
var
  R: TCreditCheckResult;
begin
  R := CheckCredit(MakeC006, 1);
  Assert.AreEqual(Int64(-20000), R.AvailableCreditCents);
  Assert.AreEqual(Ord(dcHold), Ord(R.Decision));
  Assert.AreEqual(Int64(20001), R.ShortfallCents);
  Assert.AreEqual('Held: order exceeds available credit of -$200.00 by $200.01.', R.ReasonText);
end;

procedure TCheckTests.DecisionStrings;
begin
  Assert.AreEqual('approve', DecisionToString(dcApprove));
  Assert.AreEqual('hold', DecisionToString(dcHold));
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
    '"invoices":[{"id":"I","amountCents":1,"status":"paid"}],"payments":[]}]}');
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

initialization
  TDUnitX.RegisterTestFixture(TParseTests);
  TDUnitX.RegisterTestFixture(TFormatTests);
  TDUnitX.RegisterTestFixture(TBalanceTests);
  TDUnitX.RegisterTestFixture(TCheckTests);
  TDUnitX.RegisterTestFixture(TOverLimitTests);
  TDUnitX.RegisterTestFixture(TLoaderTests);

end.
