unit IsoDates;

{ Calendar dates without TDateTime or the machine locale. Strict YYYY-MM-DD parsing
  (ASCII digits only, real Gregorian date, year 1-9999) and a day number whose
  differences are exact. }

interface

type
  TIsoDate = record
    Year, Month, Day: Integer;
  end;

function TryParseIsoDate(const Text: string; out D: TIsoDate): Boolean;
/// Days since a fixed epoch (1970-01-01 = 0); only differences matter.
function DayNumber(const D: TIsoDate): Int64;
/// The calendar date Days days after D (before it when Days is negative).
function AddDays(const D: TIsoDate; Days: Integer): TIsoDate;
/// The date as YYYY-MM-DD.
function IsoDateText(const D: TIsoDate): string;
function IsoDateFromDateTime(Value: TDateTime): TIsoDate;
/// The UTC calendar date now (Ruling P1: the default when no as-of date is given).
function TodayUtc: TIsoDate;

implementation

uses
  System.SysUtils,
  System.DateUtils;

function IsLeapYear(Year: Integer): Boolean;
begin
  Result := ((Year mod 4 = 0) and (Year mod 100 <> 0)) or (Year mod 400 = 0);
end;

function DaysInMonth(Year, Month: Integer): Integer;
begin
  case Month of
    1, 3, 5, 7, 8, 10, 12: Result := 31;
    4, 6, 9, 11: Result := 30;
  else
    if IsLeapYear(Year) then
      Result := 29
    else
      Result := 28;
  end;
end;

function TryParseIsoDate(const Text: string; out D: TIsoDate): Boolean;
var
  I: Integer;
  C: Char;
begin
  Result := False;
  D.Year := 0;
  D.Month := 0;
  D.Day := 0;
  if Length(Text) <> 10 then
    Exit;
  for I := 1 to 10 do
  begin
    C := Text[I];
    if (I = 5) or (I = 8) then
    begin
      if C <> '-' then
        Exit;
    end
    else
    begin
      if (C < '0') or (C > '9') then
        Exit;
      if I <= 4 then
        D.Year := D.Year * 10 + (Ord(C) - Ord('0'))
      else if I <= 7 then
        D.Month := D.Month * 10 + (Ord(C) - Ord('0'))
      else
        D.Day := D.Day * 10 + (Ord(C) - Ord('0'));
    end;
  end;
  if (D.Year < 1) or (D.Month < 1) or (D.Month > 12) or (D.Day < 1) or
    (D.Day > DaysInMonth(D.Year, D.Month)) then
  begin
    D.Year := 0;
    D.Month := 0;
    D.Day := 0;
    Exit;
  end;
  Result := True;
end;

// Civil-from-days family (days_from_civil), proleptic Gregorian, on Int64.
function DayNumber(const D: TIsoDate): Int64;
var
  Y, Era, YearOfEra, DayOfYear, DayOfEra, MonthShifted: Int64;
begin
  Y := D.Year;
  if D.Month <= 2 then
    Dec(Y);
  if Y >= 0 then
    Era := Y div 400
  else
    Era := (Y - 399) div 400;
  YearOfEra := Y - Era * 400;
  if D.Month > 2 then
    MonthShifted := D.Month - 3
  else
    MonthShifted := D.Month + 9;
  DayOfYear := (153 * MonthShifted + 2) div 5 + D.Day - 1;
  DayOfEra := YearOfEra * 365 + YearOfEra div 4 - YearOfEra div 100 + DayOfYear;
  Result := Era * 146097 + DayOfEra - 719468;
end;

// The inverse of DayNumber (civil_from_days), proleptic Gregorian, on Int64.
function DateFromDayNumber(N: Int64): TIsoDate;
var
  Z, Era, DayOfEra, YearOfEra, DayOfYear, MonthShifted, Y: Int64;
begin
  Z := N + 719468;
  if Z >= 0 then
    Era := Z div 146097
  else
    Era := (Z - 146096) div 146097;
  DayOfEra := Z - Era * 146097;
  YearOfEra := (DayOfEra - DayOfEra div 1460 + DayOfEra div 36524 - DayOfEra div 146096) div 365;
  Y := YearOfEra + Era * 400;
  DayOfYear := DayOfEra - (365 * YearOfEra + YearOfEra div 4 - YearOfEra div 100);
  MonthShifted := (5 * DayOfYear + 2) div 153;
  Result.Day := Integer(DayOfYear - (153 * MonthShifted + 2) div 5 + 1);
  if MonthShifted < 10 then
    Result.Month := Integer(MonthShifted + 3)
  else
    Result.Month := Integer(MonthShifted - 9);
  if Result.Month <= 2 then
    Inc(Y);
  Result.Year := Integer(Y);
end;

function AddDays(const D: TIsoDate; Days: Integer): TIsoDate;
begin
  Result := DateFromDayNumber(DayNumber(D) + Days);
end;

function IsoDateText(const D: TIsoDate): string;
begin
  Result := Format('%.4d-%.2d-%.2d', [D.Year, D.Month, D.Day]);
end;

function IsoDateFromDateTime(Value: TDateTime): TIsoDate;
var
  Y, M, Dd: Word;
begin
  DecodeDate(Value, Y, M, Dd);
  Result.Year := Y;
  Result.Month := M;
  Result.Day := Dd;
end;

function TodayUtc: TIsoDate;
begin
  Result := IsoDateFromDateTime(TTimeZone.Local.ToUniversalTime(Now));
end;

end.
