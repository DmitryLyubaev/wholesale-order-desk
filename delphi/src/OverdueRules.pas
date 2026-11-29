unit OverdueRules;

{ Overdue invoices: open invoices are paid off oldest first (due date, then id) by the
  cleared payments; what is still unpaid and more than 30 days past due is overdue. }

interface

uses
  CreditRules,
  IsoDates;

type
  TOverdueSummary = record
    OverdueCents: Int64;
    HasOldest: Boolean;
    OldestInvoiceId: string;
    OldestDays: Integer;
  end;

function SummariseOverdue(const Customer: TCustomer; const AsOf: TIsoDate): TOverdueSummary;

implementation

uses
  System.SysUtils,
  System.Generics.Collections,
  System.Generics.Defaults;

const
  OverdueAfterDays = 30;

type
  TOpenInvoice = record
    Id: string;
    DueDate: TIsoDate;
    DueDay: Int64;
    AmountCents: Int64;
    UnpaidCents: Int64;
  end;

function SummariseOverdue(const Customer: TCustomer; const AsOf: TIsoDate): TOverdueSummary;
var
  Open: TArray<TOpenInvoice>;
  Count, I: Integer;
  Remaining, Absorbed, AsOfDay: Int64;
  Days: Int64;
  Inv: TInvoice;
  Found: Boolean;
  BestDay: Int64;
  BestId: string;
begin
  Result.OverdueCents := 0;
  Result.HasOldest := False;
  Result.OldestInvoiceId := '';
  Result.OldestDays := 0;
  AsOfDay := DayNumber(AsOf);

  SetLength(Open, Length(Customer.Invoices));
  Count := 0;
  for Inv in Customer.Invoices do
    if Inv.Status = isOpen then
    begin
      Open[Count].Id := Inv.Id;
      Open[Count].DueDate := Inv.DueDate;
      Open[Count].DueDay := DayNumber(Inv.DueDate);
      Open[Count].AmountCents := Inv.AmountCents;
      Open[Count].UnpaidCents := 0;
      Inc(Count);
    end;
  SetLength(Open, Count);

  TArray.Sort<TOpenInvoice>(Open, TComparer<TOpenInvoice>.Construct(
    function(const A, B: TOpenInvoice): Integer
    begin
      if A.DueDay < B.DueDay then
        Result := -1
      else if A.DueDay > B.DueDay then
        Result := 1
      else
        Result := CompareStr(A.Id, B.Id);
    end));

  Remaining := ClearedPaymentsCents(Customer);
  for I := 0 to Count - 1 do
  begin
    if Remaining < Open[I].AmountCents then
      Absorbed := Remaining
    else
      Absorbed := Open[I].AmountCents;
    Dec(Remaining, Absorbed);
    Open[I].UnpaidCents := Open[I].AmountCents - Absorbed;
    Days := AsOfDay - Open[I].DueDay;
    if (Open[I].UnpaidCents > 0) and (Days > OverdueAfterDays) then
      Inc(Result.OverdueCents, Open[I].UnpaidCents);
  end;

  // The oldest overdue invoice is chosen on its own, not by position in the sorted copy.
  Found := False;
  BestDay := 0;
  BestId := '';
  for I := 0 to Count - 1 do
    if (Open[I].UnpaidCents > 0) and (AsOfDay - Open[I].DueDay > OverdueAfterDays) then
      if (not Found) or (Open[I].DueDay < BestDay) or
        ((Open[I].DueDay = BestDay) and (CompareStr(Open[I].Id, BestId) < 0)) then
      begin
        Found := True;
        BestDay := Open[I].DueDay;
        BestId := Open[I].Id;
      end;
  if Found then
  begin
    Result.HasOldest := True;
    Result.OldestInvoiceId := BestId;
    Result.OldestDays := Integer(AsOfDay - BestDay);
  end;
end;

end.
