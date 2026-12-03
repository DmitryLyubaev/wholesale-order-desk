unit StockRules;

{ Pure stock allocation: no UI, no file access. Lines are walked in request order; each takes
  what is left of its product's available quantity, and the rest is short. Prices are not
  touched by stock. }

interface

uses
  System.Math, PricingRules;

type
  TStockShortage = record
    ProductId: string;
    OrderedQuantity, AvailableQuantity: Integer;
  end;

/// Fills AllocatedQuantity and ShortQuantity on every line by walking them in order.
procedure AllocateStock(const Products: TArray<TProduct>; var Lines: TArray<TPricedLine>);
/// The products with at least one short line, in the order of each product's first line.
function StockShortages(const Products: TArray<TProduct>;
  const Lines: TArray<TPricedLine>): TArray<TStockShortage>;

implementation

function IndexOfProduct(const Products: TArray<TProduct>; const Id: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(Products) do
    if Products[I].Id = Id then
      Exit(I);
  Result := -1;
end;

function FindAvailable(const Products: TArray<TProduct>; const Id: string): Integer;
var
  P: Integer;
begin
  P := IndexOfProduct(Products, Id);
  if P < 0 then
    Result := 0
  else
    Result := Products[P].AvailableQuantity;
end;

procedure AllocateStock(const Products: TArray<TProduct>; var Lines: TArray<TPricedLine>);
var
  Left: TArray<Integer>;
  I, P, Allocated: Integer;
begin
  SetLength(Left, Length(Products));
  for P := 0 to High(Products) do
    Left[P] := Products[P].AvailableQuantity;
  for I := 0 to High(Lines) do
  begin
    P := IndexOfProduct(Products, Lines[I].ProductId);
    if P < 0 then
    begin
      Lines[I].AllocatedQuantity := 0;
      Lines[I].ShortQuantity := Lines[I].Quantity;
      Continue;
    end;
    Allocated := Min(Lines[I].Quantity, Left[P]);
    Lines[I].AllocatedQuantity := Allocated;
    Lines[I].ShortQuantity := Lines[I].Quantity - Allocated;
    Dec(Left[P], Allocated);
  end;
end;

function StockShortages(const Products: TArray<TProduct>;
  const Lines: TArray<TPricedLine>): TArray<TStockShortage>;
var
  I, J, Count, Ordered: Integer;
  Seen, Short: Boolean;
begin
  Count := 0;
  SetLength(Result, 0);
  for I := 0 to High(Lines) do
  begin
    Seen := False;
    for J := 0 to I - 1 do
      if Lines[J].ProductId = Lines[I].ProductId then
      begin
        Seen := True;
        Break;
      end;
    if Seen then
      Continue;
    Ordered := 0;
    Short := False;
    for J := I to High(Lines) do
      if Lines[J].ProductId = Lines[I].ProductId then
      begin
        Inc(Ordered, Lines[J].Quantity);
        if Lines[J].ShortQuantity > 0 then
          Short := True;
      end;
    if Short then
    begin
      SetLength(Result, Count + 1);
      Result[Count].ProductId := Lines[I].ProductId;
      Result[Count].OrderedQuantity := Ordered;
      Result[Count].AvailableQuantity := FindAvailable(Products, Lines[I].ProductId);
      Inc(Count);
    end;
  end;
end;

end.
