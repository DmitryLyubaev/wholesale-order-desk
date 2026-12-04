unit OrderListText;

{ The text of one item of the Saved orders drop-down. Month names are a fixed English list,
  never the Windows locale. }

interface

uses
  OrderStore;

/// '2026-12-03' reads '3 Dec 2026'; no date ('') reads as an em dash (U+2014).
function OrderDateText(const IsoText: string): string;

/// '{n} . {date} . {open|cancelled} . {money} . {lines}' with U+00B7 between the parts.
function SavedOrderText(const O: TListedOrder): string;

implementation

uses
  System.SysUtils,
  CreditRules;

const
  MonthNames: array[1..12] of string = ('Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul',
    'Aug', 'Sep', 'Oct', 'Nov', 'Dec');
  Sep = ' ' + #$00B7 + ' ';

function OrderDateText(const IsoText: string): string;
var
  Month, Day: Integer;
begin
  Result := #$2014;
  if Length(IsoText) <> 10 then
    Exit;
  Month := StrToIntDef(Copy(IsoText, 6, 2), 0);
  Day := StrToIntDef(Copy(IsoText, 9, 2), 0);
  if (Month < 1) or (Month > 12) or (Day < 1) then
    Exit;
  Result := IntToStr(Day) + ' ' + MonthNames[Month] + ' ' + Copy(IsoText, 1, 4);
end;

function LinesText(const Lines: TArray<TStoredLine>): string;
var
  I, Shown: Integer;
begin
  Result := '';
  Shown := Length(Lines);
  if Shown > 2 then
    Shown := 2;
  for I := 0 to Shown - 1 do
  begin
    if I > 0 then
      Result := Result + ', ';
    Result := Result + Lines[I].ProductId + ' ' + #$00D7 + ' ' + IntToStr(Lines[I].Quantity);
  end;
  if Length(Lines) > 2 then
    Result := Result + ' +' + IntToStr(Length(Lines) - 2) + ' more';
end;

function SavedOrderText(const O: TListedOrder): string;
var
  State: string;
begin
  if O.Cancelled then
    State := 'cancelled'
  else
    State := 'open';
  Result := IntToStr(O.OrderId) + Sep + OrderDateText(O.OrderDate) + Sep + State + Sep +
    FormatMoney(O.OrderTotalCents) + Sep + LinesText(O.Lines);
end;

end.
