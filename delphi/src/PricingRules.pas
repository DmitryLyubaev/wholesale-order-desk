unit PricingRules;

{ Pure quantity pricing: no UI, no file access, no floating point, no locale.
  Lines for the same product combine to reach a price break; each line is charged its own
  quantity at the reached break's unit price. }

interface

uses
  System.SysUtils;

type
  TPriceBreak = record
    MinQuantity: Integer;
    UnitPriceCents: Int64;
  end;

  TProduct = record
    Id, Name: string;
    AvailableQuantity: Integer;
    Breaks: TArray<TPriceBreak>;
  end;

  TOrderLineInput = record
    ProductId, QuantityText: string;
  end;

  TPricedLine = record
    ProductId, ProductName: string;
    Quantity, PricedQuantity, BreakMinQuantity: Integer;
    UnitPriceCents, LineTotalCents: Int64;
    /// Set by AllocateStock; PriceOrder leaves both 0.
    AllocatedQuantity, ShortQuantity: Integer;
  end;

  TPricingError = (peNone, peInvalidQuantity, peUnknownProduct, peOrderTotalTooLarge);

  TPricingResult = record
    Error: TPricingError;
    /// 1-based; 0 when Error = peNone or peOrderTotalTooLarge.
    ErrorLine: Integer;
    Lines: TArray<TPricedLine>;
    OrderTotalCents: Int64;
  end;

const
  MaxQuantity = 9999;
  MaxOrderTotalCents = 99999999999;

/// Accepts ^[0-9]{1,4}$ (ASCII digits only) with a value from 1 to 9999.
function TryParseQuantity(const Text: string; out Quantity: Integer): Boolean;
/// The break that applies to a combined quantity: the last one whose minimum is reached.
function ReachedBreak(const Product: TProduct; Quantity: Integer): TPriceBreak;
function PriceOrder(const Products: TArray<TProduct>;
  const Lines: TArray<TOrderLineInput>): TPricingResult;

implementation

function TryParseQuantity(const Text: string; out Quantity: Integer): Boolean;
var
  I: Integer;
  C: Char;
begin
  Result := False;
  Quantity := 0;
  if (Length(Text) < 1) or (Length(Text) > 4) then
    Exit;
  for I := 1 to Length(Text) do
  begin
    C := Text[I];
    if (C < '0') or (C > '9') then
    begin
      Quantity := 0;
      Exit;
    end;
    Quantity := Quantity * 10 + (Ord(C) - Ord('0'));
  end;
  if Quantity < 1 then
    Exit;
  Result := True;
end;

function ReachedBreak(const Product: TProduct; Quantity: Integer): TPriceBreak;
var
  Breaks: TArray<TPriceBreak>;
  I: Integer;
begin
  Breaks := Product.Breaks;
  Result := Breaks[0];
  for I := 1 to High(Breaks) do
  begin
    if Quantity >= Breaks[I].MinQuantity then
      Result := Breaks[I];
  end;
end;

function FindProductIndex(const Products: TArray<TProduct>; const Id: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(Products) do
    if Products[I].Id = Id then
      Exit(I);
  Result := -1;
end;

function PriceOrder(const Products: TArray<TProduct>;
  const Lines: TArray<TOrderLineInput>): TPricingResult;
var
  Quantities: TArray<Integer>;
  Indexes: TArray<Integer>;
  Combined: TArray<Integer>;
  I: Integer;
  Reached: TPriceBreak;
  LineTotal: Int64;
begin
  Result.Error := peNone;
  Result.ErrorLine := 0;
  Result.Lines := nil;
  Result.OrderTotalCents := 0;

  SetLength(Quantities, Length(Lines));
  SetLength(Indexes, Length(Lines));
  for I := 0 to High(Lines) do
  begin
    if not TryParseQuantity(Lines[I].QuantityText, Quantities[I]) then
    begin
      Result.Error := peInvalidQuantity;
      Result.ErrorLine := I + 1;
      Exit;
    end;
    Indexes[I] := FindProductIndex(Products, Lines[I].ProductId);
    if Indexes[I] < 0 then
    begin
      Result.Error := peUnknownProduct;
      Result.ErrorLine := I + 1;
      Exit;
    end;
  end;

  SetLength(Combined, Length(Products));
  for I := 0 to High(Lines) do
  begin
    Inc(Combined[Indexes[I]], Quantities[I]);
    if Combined[Indexes[I]] > MaxQuantity then
    begin
      Result.Error := peInvalidQuantity;
      Result.ErrorLine := I + 1;
      Exit;
    end;
  end;

  SetLength(Result.Lines, Length(Lines));
  for I := 0 to High(Lines) do
  begin
    Reached := ReachedBreak(Products[Indexes[I]], Combined[Indexes[I]]);
    // Quantity <= 9999 and price <= 99,999,999,999, so the product fits Int64.
    LineTotal := Int64(Quantities[I]) * Reached.UnitPriceCents;
    if LineTotal > MaxOrderTotalCents then
    begin
      Result.Error := peOrderTotalTooLarge;
      Result.Lines := nil;
      Result.OrderTotalCents := 0;
      Exit;
    end;
    Inc(Result.OrderTotalCents, LineTotal);
    if Result.OrderTotalCents > MaxOrderTotalCents then
    begin
      Result.Error := peOrderTotalTooLarge;
      Result.Lines := nil;
      Result.OrderTotalCents := 0;
      Exit;
    end;
    Result.Lines[I].ProductId := Products[Indexes[I]].Id;
    Result.Lines[I].ProductName := Products[Indexes[I]].Name;
    Result.Lines[I].Quantity := Quantities[I];
    Result.Lines[I].PricedQuantity := Combined[Indexes[I]];
    Result.Lines[I].BreakMinQuantity := Reached.MinQuantity;
    Result.Lines[I].UnitPriceCents := Reached.UnitPriceCents;
    Result.Lines[I].LineTotalCents := LineTotal;
    Result.Lines[I].AllocatedQuantity := 0;
    Result.Lines[I].ShortQuantity := 0;
  end;
end;

end.
