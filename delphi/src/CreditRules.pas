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
  end;

/// Accepts ^[0-9]{1,9}(\.[0-9]{1,2})?$ (ASCII digits only) with a value > 0.
function TryParseOrderTotal(const Text: string; out Cents: Int64): Boolean;
/// '$' + comma thousands + '.' + 2 decimals; negatives read '-$200.00'.
function FormatMoney(Cents: Int64): string;
/// Sum of the cleared payments: the one place that total is computed.
function ClearedPaymentsCents(const Customer: TCustomer): Int64;
function BalanceOwedCents(const Customer: TCustomer): Int64;
function PendingPaymentsCents(const Customer: TCustomer): Int64;
function CheckCredit(const Customer: TCustomer; OrderTotalCents: Int64;
  const AsOf: TIsoDate): TCreditCheckResult;
/// Allocates stock to the priced lines, then checks credit and stock on the priced order's
/// total, with the allocated lines attached to the result.
function CheckPricedOrder(const Customer: TCustomer; const Products: TArray<TProduct>;
  const Priced: TPricingResult; const AsOf: TIsoDate): TCreditCheckResult;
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

function CheckWithStock(const Customer: TCustomer; OrderTotalCents: Int64;
  const AsOf: TIsoDate; const Shortages: TArray<TStockShortage>): TCreditCheckResult;
var
  Overdue: TOverdueSummary;
  Exceeds: Boolean;
  Items: string;
  I: Integer;
begin
  Overdue := SummariseOverdue(Customer, AsOf);
  Result.CustomerId := Customer.Id;
  Result.CustomerName := Customer.Name;
  Result.CreditLimitCents := Customer.CreditLimitCents;
  Result.BalanceOwedCents := BalanceOwedCents(Customer);
  Result.PendingPaymentsCents := PendingPaymentsCents(Customer);
  Result.AvailableCreditCents := Result.CreditLimitCents - Result.BalanceOwedCents;
  Result.OrderTotalCents := OrderTotalCents;
  Result.OverdueCents := Overdue.OverdueCents;
  Result.HasOldestOverdue := Overdue.HasOldest;
  Result.OldestOverdueInvoiceId := Overdue.OldestInvoiceId;
  Result.OldestOverdueDays := Overdue.OldestDays;
  Result.HasLines := False;
  Result.Lines := nil;

  Exceeds := OrderTotalCents > Result.AvailableCreditCents;
  if Exceeds then
    Result.ShortfallCents := OrderTotalCents - Result.AvailableCreditCents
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
    Result.ReasonText := 'Approved: order is within available credit of ' +
      FormatMoney(Result.AvailableCreditCents) + '.';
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
        FormatMoney(Result.AvailableCreditCents) + ' by ' +
        FormatMoney(Result.ShortfallCents) + '.';
  end
  else if Exceeds then
    Result.ReasonText := 'Held: order exceeds available credit of ' +
      FormatMoney(Result.AvailableCreditCents) + ' by ' +
      FormatMoney(Result.ShortfallCents) + '.'
  else
    Result.ReasonText := '';
  if Length(Shortages) > 0 then
  begin
    Items := '';
    for I := 0 to High(Shortages) do
    begin
      if I > 0 then
        Items := Items + ', ';
      Items := Items + Shortages[I].ProductId + ' (' + IntToStr(Shortages[I].OrderedQuantity) +
        ' ordered, ' + IntToStr(Shortages[I].AvailableQuantity) + ' available)';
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
  Result := CheckWithStock(Customer, OrderTotalCents, AsOf, nil);
end;

function CheckPricedOrder(const Customer: TCustomer; const Products: TArray<TProduct>;
  const Priced: TPricingResult; const AsOf: TIsoDate): TCreditCheckResult;
var
  Lines: TArray<TPricedLine>;
begin
  Lines := Copy(Priced.Lines);
  AllocateStock(Products, Lines);
  Result := CheckWithStock(Customer, Priced.OrderTotalCents, AsOf, StockShortages(Products, Lines));
  Result.HasLines := True;
  Result.Lines := Lines;
end;

end.
