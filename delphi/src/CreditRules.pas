unit CreditRules;

{ Pure credit rules: no UI, no file access, no floating point, no locale. }

interface

uses
  IsoDates,
  PricingRules,
  StockRules;

type
  TInvoiceStatus = (isOpen, isCancelled);
  TPaymentStatus = (psCleared, psPending);

  TInvoice = record
    Id: string;
    AmountCents: Int64;
    Status: TInvoiceStatus;
    DueDate: TIsoDate;
  end;

  TPayment = record
    Id: string;
    AmountCents: Int64;
    Status: TPaymentStatus;
  end;

  TCustomer = record
    Id, Name: string;
    CreditLimitCents: Int64;
    Invoices: TArray<TInvoice>;
    Payments: TArray<TPayment>;
  end;

  TDecision = (dcApprove, dcHold);

  TCreditCheckResult = record
    CustomerId, CustomerName: string;
    CreditLimitCents, BalanceOwedCents, PendingPaymentsCents,
    AvailableCreditCents, OrderTotalCents, ShortfallCents: Int64;
    Decision: TDecision;
    ReasonCode, ReasonText: string;
    HoldReasons: TArray<string>;
    OverdueCents: Int64;
    HasOldestOverdue: Boolean;
    OldestOverdueInvoiceId: string;
    OldestOverdueDays: Integer;
    HasLines: Boolean;
    Lines: TArray<TPricedLine>;
    HasPartialTotals: Boolean;
    ShipTotalCents, BackOrderTotalCents: Int64;
    HasAmendment: Boolean;
    OriginalTotalCents, AmendmentDeltaCents: Int64;
  end;

  TOpenQuantity = record
    ProductId: string;
    Quantity: Integer;
  end;

  /// What saved orders take from a check: CreditCents is the sum of the checked customer's open
  /// order totals; Quantities hold every customer's open quantity per product (release 8).
  /// DispatchedInvoices are the checked customer's dispatched orders as open invoices ORD-{n};
  /// DispatchedQuantities hold every customer's dispatched quantity per product (release 11).
  TOpenOrders = record
    CreditCents: Int64;
    Quantities: TArray<TOpenQuantity>;
    DispatchedInvoices: TArray<TInvoice>;
    DispatchedQuantities: TArray<TOpenQuantity>;
  end;

/// Accepts ^[0-9]{1,9}(\.[0-9]{1,2})?$ (ASCII digits only) with a value > 0.
function TryParseOrderTotal(const Text: string; out Cents: Int64): Boolean;
/// '$' + comma thousands + '.' + 2 decimals; negatives read '-$200.00'.
function FormatMoney(Cents: Int64): string;
/// Sum of the cleared payments: the one place that total is computed.
function ClearedPaymentsCents(const Customer: TCustomer): Int64;
function BalanceOwedCents(const Customer: TCustomer): Int64;
function PendingPaymentsCents(const Customer: TCustomer): Int64;
/// No open or dispatched orders: every check gives release 7's result.
function NoOpenOrders: TOpenOrders;
/// The customer with Open's dispatched invoices after the data file's invoices: what the
/// release 1 and 2 rules (balance owed, overdue) run on in every check that counts Open.
function WithDispatchedInvoices(const Customer: TCustomer; const Open: TOpenOrders): TCustomer;
/// CheckCredit with NoOpenOrders.
function CheckCredit(const Customer: TCustomer; OrderTotalCents: Int64;
  const AsOf: TIsoDate): TCreditCheckResult; overload;
/// A typed total: open orders count for credit only (there are no lines for stock).
function CheckCredit(const Customer: TCustomer; OrderTotalCents: Int64;
  const AsOf: TIsoDate; const Open: TOpenOrders): TCreditCheckResult; overload;
/// CheckPricedOrder with NoOpenOrders.
function CheckPricedOrder(const Customer: TCustomer; const Products: TArray<TProduct>;
  const Priced: TPricingResult; const AsOf: TIsoDate;
  AllowPartial: Boolean = False): TCreditCheckResult; overload;
/// Allocates stock to the priced lines, then checks credit and stock on the priced order's
/// total, with the allocated lines attached to the result. With AllowPartial the result also
/// carries the ship and back order amounts; when some line ships and some line is short, credit
/// is checked on the shipment alone and stock is no longer a hold reason. Open orders take their
/// credit off the available credit and their quantities off the catalogue before allocation.
function CheckPricedOrder(const Customer: TCustomer; const Products: TArray<TProduct>;
  const Priced: TPricingResult; const AsOf: TIsoDate; AllowPartial: Boolean;
  const Open: TOpenOrders): TCreditCheckResult; overload;
/// CheckAmendedOrder with NoOpenOrders.
function CheckAmendedOrder(const Customer: TCustomer; const Products: TArray<TProduct>;
  const Priced, OriginalPriced: TPricingResult; const AsOf: TIsoDate;
  AllowPartial: Boolean = False): TCreditCheckResult; overload;
/// CheckPricedOrder on the amended order, then the amendment rules against the priced original
/// lines: an amendment that only reduces the order is approved as such; any other amendment
/// keeps the priced check's result and adds a closing sentence about the change in total. Open
/// must leave out the amended order itself.
function CheckAmendedOrder(const Customer: TCustomer; const Products: TArray<TProduct>;
  const Priced, OriginalPriced: TPricingResult; const AsOf: TIsoDate; AllowPartial: Boolean;
  const Open: TOpenOrders): TCreditCheckResult; overload;
function DecisionToString(D: TDecision): string;

implementation

uses
  System.SysUtils,
  OverdueRules;

function TryParseOrderTotal(const Text: string; out Cents: Int64): Boolean;
var
  I, WholeDigits, FracDigits: Integer;
  Whole, Frac: Int64;
  SeenPoint: Boolean;
  C: Char;
begin
  Result := False;
  Cents := 0;
  Whole := 0;
  Frac := 0;
  WholeDigits := 0;
  FracDigits := 0;
  SeenPoint := False;
  for I := 1 to Length(Text) do
  begin
    C := Text[I];
    if (C >= '0') and (C <= '9') then
    begin
      if SeenPoint then
      begin
        Inc(FracDigits);
        if FracDigits > 2 then
          Exit;
        Frac := Frac * 10 + (Ord(C) - Ord('0'));
      end
      else
      begin
        Inc(WholeDigits);
        if WholeDigits > 9 then
          Exit;
        Whole := Whole * 10 + (Ord(C) - Ord('0'));
      end;
    end
    else if (C = '.') and not SeenPoint then
      SeenPoint := True
    else
      Exit;
  end;
  if WholeDigits = 0 then
    Exit;
  if SeenPoint and (FracDigits = 0) then
    Exit;
  if FracDigits = 1 then
    Frac := Frac * 10;
  Whole := Whole * 100 + Frac;
  if Whole <= 0 then
    Exit;
  Cents := Whole;
  Result := True;
end;

function FormatMoney(Cents: Int64): string;
var
  Magnitude: UInt64;
  Digits, Whole: string;
  I, Count: Integer;
begin
  if Cents < 0 then
    Magnitude := UInt64(-(Cents + 1)) + 1
  else
    Magnitude := UInt64(Cents);
  Digits := UIntToStr(Magnitude);
  while Length(Digits) < 3 do
    Digits := '0' + Digits;
  Whole := '';
  Count := 0;
  for I := Length(Digits) - 2 downto 1 do
  begin
    if (Count > 0) and (Count mod 3 = 0) then
      Whole := ',' + Whole;
    Whole := Digits[I] + Whole;
    Inc(Count);
  end;
  Result := '$' + Whole + '.' + Copy(Digits, Length(Digits) - 1, 2);
  if Cents < 0 then
    Result := '-' + Result;
end;

function ClearedPaymentsCents(const Customer: TCustomer): Int64;
var
  Pay: TPayment;
begin
  Result := 0;
  for Pay in Customer.Payments do
    if Pay.Status = psCleared then
      Inc(Result, Pay.AmountCents);
end;

function BalanceOwedCents(const Customer: TCustomer): Int64;
var
  Inv: TInvoice;
begin
  Result := 0;
  for Inv in Customer.Invoices do
    if Inv.Status = isOpen then
      Inc(Result, Inv.AmountCents);
  Dec(Result, ClearedPaymentsCents(Customer));
end;

function PendingPaymentsCents(const Customer: TCustomer): Int64;
var
  Pay: TPayment;
begin
  Result := 0;
  for Pay in Customer.Payments do
    if Pay.Status = psPending then
      Inc(Result, Pay.AmountCents);
end;

function DecisionToString(D: TDecision): string;
begin
  if D = dcApprove then
    Result := 'approve'
  else
    Result := 'hold';
end;

function NoOpenOrders: TOpenOrders;
begin
  Result.CreditCents := 0;
  Result.Quantities := nil;
  Result.DispatchedInvoices := nil;
  Result.DispatchedQuantities := nil;
end;

function WithDispatchedInvoices(const Customer: TCustomer; const Open: TOpenOrders): TCustomer;
begin
  Result := Customer;
  Result.Invoices := Customer.Invoices + Open.DispatchedInvoices;
end;

// A product's quantity in a per-product list; 0 when it is not listed.
function QuantityOf(const Quantities: TArray<TOpenQuantity>; const ProductId: string): Integer;
var
  Q: TOpenQuantity;
begin
  Result := 0;
  for Q in Quantities do
    if Q.ProductId = ProductId then
      Inc(Result, Q.Quantity);
end;

// The open quantity of a product over every open order; 0 when it has none.
function OpenQuantityOf(const Open: TOpenOrders; const ProductId: string): Integer;
begin
  Result := QuantityOf(Open.Quantities, ProductId);
end;

// The catalogue with each product's dispatched and open quantities taken off its available
// quantity (never below 0), for the allocation and the shortages.
function NetOfOpenOrders(const Products: TArray<TProduct>;
  const Open: TOpenOrders): TArray<TProduct>;
var
  I, Left: Integer;
begin
  Result := Copy(Products);
  for I := 0 to High(Result) do
  begin
    Left := Result[I].AvailableQuantity - QuantityOf(Open.DispatchedQuantities, Result[I].Id) -
      OpenQuantityOf(Open, Result[I].Id);
    if Left < 0 then
      Left := 0;
    Result[I].AvailableQuantity := Left;
  end;
end;

// What follows every "available credit of": the amount, then the open orders' share when
// there is one.
function AvailableCreditText(AvailableCents, OpenCents: Int64): string;
begin
  Result := FormatMoney(AvailableCents);
  if OpenCents > 0 then
    Result := Result + ' (' + FormatMoney(OpenCents) + ' on open orders)';
end;

// CreditCents is the amount checked against available credit: the order total, or the
// shipment when Partial applies (then BackOrderCents is the sentence's amount). Shortages carry
// the net available quantities; Open is what they were netted by. Every check (typed, priced,
// amended) ends here, so the dispatched invoices are added here, once.
function CheckWithStock(const DataCustomer: TCustomer; OrderTotalCents, CreditCents: Int64;
  const AsOf: TIsoDate; const Shortages: TArray<TStockShortage>; Partial: Boolean;
  ShipCents, BackOrderCents: Int64; const Open: TOpenOrders): TCreditCheckResult;
var
  Customer: TCustomer;
  Overdue: TOverdueSummary;
  Exceeds: Boolean;
  Items: string;
  I, OpenQuantity: Integer;
begin
  Customer := WithDispatchedInvoices(DataCustomer, Open);
  Overdue := SummariseOverdue(Customer, AsOf);
  Result.CustomerId := Customer.Id;
  Result.CustomerName := Customer.Name;
  Result.CreditLimitCents := Customer.CreditLimitCents;
  Result.BalanceOwedCents := BalanceOwedCents(Customer);
  Result.PendingPaymentsCents := PendingPaymentsCents(Customer);
  Result.AvailableCreditCents := Result.CreditLimitCents - Result.BalanceOwedCents -
    Open.CreditCents;
  Result.OrderTotalCents := OrderTotalCents;
  Result.OverdueCents := Overdue.OverdueCents;
  Result.HasOldestOverdue := Overdue.HasOldest;
  Result.OldestOverdueInvoiceId := Overdue.OldestInvoiceId;
  Result.OldestOverdueDays := Overdue.OldestDays;
  Result.HasLines := False;
  Result.Lines := nil;
  Result.HasPartialTotals := False;
  Result.ShipTotalCents := 0;
  Result.BackOrderTotalCents := 0;
  Result.HasAmendment := False;
  Result.OriginalTotalCents := 0;
  Result.AmendmentDeltaCents := 0;

  Exceeds := CreditCents > Result.AvailableCreditCents;
  if Exceeds then
    Result.ShortfallCents := CreditCents - Result.AvailableCreditCents
  else
    Result.ShortfallCents := 0;

  SetLength(Result.HoldReasons, 0);
  if Overdue.OverdueCents > 0 then
  begin
    SetLength(Result.HoldReasons, Length(Result.HoldReasons) + 1);
    Result.HoldReasons[High(Result.HoldReasons)] := 'OVERDUE_INVOICE';
  end;
  if Exceeds then
  begin
    SetLength(Result.HoldReasons, Length(Result.HoldReasons) + 1);
    Result.HoldReasons[High(Result.HoldReasons)] := 'EXCEEDS_AVAILABLE_CREDIT';
  end;
  if Length(Shortages) > 0 then
  begin
    SetLength(Result.HoldReasons, Length(Result.HoldReasons) + 1);
    Result.HoldReasons[High(Result.HoldReasons)] := 'INSUFFICIENT_STOCK';
  end;

  if Length(Result.HoldReasons) = 0 then
  begin
    Result.Decision := dcApprove;
    Result.ReasonCode := 'WITHIN_AVAILABLE_CREDIT';
    if Partial then
      Result.ReasonText := 'Approved: ships ' + FormatMoney(ShipCents) +
        ' now, within available credit of ' +
        AvailableCreditText(Result.AvailableCreditCents, Open.CreditCents) + '. ' +
        FormatMoney(BackOrderCents) + ' on back order.'
    else
      Result.ReasonText := 'Approved: order is within available credit of ' +
        AvailableCreditText(Result.AvailableCreditCents, Open.CreditCents) + '.';
    Exit;
  end;

  Result.Decision := dcHold;
  Result.ReasonCode := Result.HoldReasons[0];
  if Overdue.OverdueCents > 0 then
  begin
    Result.ReasonText := 'Held: ' + FormatMoney(Overdue.OverdueCents) +
      ' overdue; oldest unpaid invoice ' + Overdue.OldestInvoiceId + ' is ' +
      IntToStr(Overdue.OldestDays) + ' days past due.';
    if Exceeds then
      Result.ReasonText := Result.ReasonText + ' It also exceeds available credit of ' +
        AvailableCreditText(Result.AvailableCreditCents, Open.CreditCents) + ' by ' +
        FormatMoney(Result.ShortfallCents) + '.';
  end
  else if Exceeds then
  begin
    if Partial then
      Result.ReasonText := 'Held: the shipment exceeds available credit of '
    else
      Result.ReasonText := 'Held: order exceeds available credit of ';
    Result.ReasonText := Result.ReasonText +
      AvailableCreditText(Result.AvailableCreditCents, Open.CreditCents) + ' by ' +
      FormatMoney(Result.ShortfallCents) + '.';
  end
  else
    Result.ReasonText := '';
  if Partial then
    Result.ReasonText := Result.ReasonText + ' ' + FormatMoney(BackOrderCents) + ' on back order.';
  if Length(Shortages) > 0 then
  begin
    Items := '';
    for I := 0 to High(Shortages) do
    begin
      if I > 0 then
        Items := Items + ', ';
      Items := Items + Shortages[I].ProductId + ' (' + IntToStr(Shortages[I].OrderedQuantity) +
        ' ordered, ' + IntToStr(Shortages[I].AvailableQuantity) + ' available';
      OpenQuantity := OpenQuantityOf(Open, Shortages[I].ProductId);
      if OpenQuantity > 0 then
        Items := Items + ', ' + IntToStr(OpenQuantity) + ' on open orders';
      Items := Items + ')';
    end;
    if Result.ReasonText = '' then
      Result.ReasonText := 'Held: not enough stock of ' + Items + '.'
    else
      Result.ReasonText := Result.ReasonText + ' There is also not enough stock of ' + Items + '.';
  end;
  if Result.PendingPaymentsCents > 0 then
    Result.ReasonText := Result.ReasonText + ' ' +
      FormatMoney(Result.PendingPaymentsCents) + ' in pending payments not yet counted.';
end;

function CheckCredit(const Customer: TCustomer; OrderTotalCents: Int64;
  const AsOf: TIsoDate): TCreditCheckResult;
begin
  Result := CheckCredit(Customer, OrderTotalCents, AsOf, NoOpenOrders);
end;

function CheckCredit(const Customer: TCustomer; OrderTotalCents: Int64;
  const AsOf: TIsoDate; const Open: TOpenOrders): TCreditCheckResult;
begin
  Result := CheckWithStock(Customer, OrderTotalCents, OrderTotalCents, AsOf, nil, False, 0, 0,
    Open);
end;

function CheckPricedOrder(const Customer: TCustomer; const Products: TArray<TProduct>;
  const Priced: TPricingResult; const AsOf: TIsoDate;
  AllowPartial: Boolean = False): TCreditCheckResult;
begin
  Result := CheckPricedOrder(Customer, Products, Priced, AsOf, AllowPartial, NoOpenOrders);
end;

function CheckPricedOrder(const Customer: TCustomer; const Products: TArray<TProduct>;
  const Priced: TPricingResult; const AsOf: TIsoDate; AllowPartial: Boolean;
  const Open: TOpenOrders): TCreditCheckResult;
var
  Net: TArray<TProduct>;
  Lines: TArray<TPricedLine>;
  Line: TPricedLine;
  ShipCents, BackCents: Int64;
  AnyShips, AnyShort, Partial: Boolean;
begin
  Net := NetOfOpenOrders(Products, Open);
  Lines := Copy(Priced.Lines);
  AllocateStock(Net, Lines);
  ShipCents := 0;
  BackCents := 0;
  AnyShips := False;
  AnyShort := False;
  for Line in Lines do
  begin
    Inc(ShipCents, Int64(Line.AllocatedQuantity) * Line.UnitPriceCents);
    Inc(BackCents, Int64(Line.ShortQuantity) * Line.UnitPriceCents);
    if Line.AllocatedQuantity > 0 then
      AnyShips := True;
    if Line.ShortQuantity > 0 then
      AnyShort := True;
  end;
  Partial := AllowPartial and AnyShips and AnyShort;
  if Partial then
    Result := CheckWithStock(Customer, Priced.OrderTotalCents, ShipCents, AsOf, nil, True,
      ShipCents, BackCents, Open)
  else
    Result := CheckWithStock(Customer, Priced.OrderTotalCents, Priced.OrderTotalCents, AsOf,
      StockShortages(Net, Lines), False, 0, 0, Open);
  Result.HasLines := True;
  Result.Lines := Lines;
  if AllowPartial then
  begin
    Result.HasPartialTotals := True;
    Result.ShipTotalCents := ShipCents;
    Result.BackOrderTotalCents := BackCents;
  end;
end;

// The combined quantity of a product across priced lines (every line of a product carries it);
// 0 when the product is absent.
function CombinedQuantity(const Lines: TArray<TPricedLine>; const ProductId: string): Integer;
var
  Line: TPricedLine;
begin
  Result := 0;
  for Line in Lines do
    if Line.ProductId = ProductId then
      Exit(Line.PricedQuantity);
end;

function CheckAmendedOrder(const Customer: TCustomer; const Products: TArray<TProduct>;
  const Priced, OriginalPriced: TPricingResult; const AsOf: TIsoDate;
  AllowPartial: Boolean = False): TCreditCheckResult;
begin
  Result := CheckAmendedOrder(Customer, Products, Priced, OriginalPriced, AsOf, AllowPartial,
    NoOpenOrders);
end;

function CheckAmendedOrder(const Customer: TCustomer; const Products: TArray<TProduct>;
  const Priced, OriginalPriced: TPricingResult; const AsOf: TIsoDate; AllowPartial: Boolean;
  const Open: TOpenOrders): TCreditCheckResult;
var
  Line: TPricedLine;
  NoneIncreased, SomeReduced, QuantitiesReduce, Reduces: Boolean;
  AnyShips, AnyShort: Boolean;
  Delta: Int64;
begin
  Result := CheckPricedOrder(Customer, Products, Priced, AsOf, AllowPartial, Open);
  Result.HasAmendment := True;
  Result.OriginalTotalCents := OriginalPriced.OrderTotalCents;
  Result.AmendmentDeltaCents := Result.OrderTotalCents - Result.OriginalTotalCents;

  NoneIncreased := True;
  for Line in Priced.Lines do
    if Line.PricedQuantity > CombinedQuantity(OriginalPriced.Lines, Line.ProductId) then
      NoneIncreased := False;
  SomeReduced := False;
  for Line in OriginalPriced.Lines do
    if CombinedQuantity(Priced.Lines, Line.ProductId) < Line.PricedQuantity then
      SomeReduced := True;
  QuantitiesReduce := NoneIncreased and SomeReduced;
  Reduces := QuantitiesReduce and (Result.OrderTotalCents <= Result.OriginalTotalCents);

  if Reduces then
  begin
    AnyShips := False;
    AnyShort := False;
    for Line in Result.Lines do
    begin
      if Line.AllocatedQuantity > 0 then
        AnyShips := True;
      if Line.ShortQuantity > 0 then
        AnyShort := True;
    end;
    Result.Decision := dcApprove;
    Result.ReasonCode := 'AMENDMENT_REDUCES_ORDER';
    Result.ShortfallCents := 0;
    SetLength(Result.HoldReasons, 0);
    Result.ReasonText := 'Approved: the amendment only reduces the order, from ' +
      FormatMoney(Result.OriginalTotalCents) + ' to ' + FormatMoney(Result.OrderTotalCents) + '.';
    if AllowPartial and AnyShips and AnyShort then
      Result.ReasonText := Result.ReasonText + ' ' +
        FormatMoney(Result.BackOrderTotalCents) + ' on back order.';
    Exit;
  end;

  Delta := Result.AmendmentDeltaCents;
  if Delta > 0 then
    Result.ReasonText := Result.ReasonText + ' The amendment adds ' + FormatMoney(Delta) + '.'
  else if Delta < 0 then
    Result.ReasonText := Result.ReasonText + ' The amendment takes off ' +
      FormatMoney(-Delta) + '.'
  else
    Result.ReasonText := Result.ReasonText + ' The amendment leaves the total unchanged.';
end;

end.
