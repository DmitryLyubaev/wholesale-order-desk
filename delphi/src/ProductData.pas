unit ProductData;

{ Loads products.json. Strict: any missing field, wrong type or invalid price break raises
  EProductDataError with the file path and the reason. }

interface

uses
  System.SysUtils,
  PricingRules;

type
  EProductDataError = class(Exception);

function LoadProducts(const Path: string): TArray<TProduct>;

implementation

uses
  System.IOUtils,
  System.JSON;

const
  MaxPriceCents = 99999999999;
  MaxAvailableQuantity = 9999;

procedure Fail(const Path, Reason: string);
begin
  raise EProductDataError.CreateFmt('Cannot use product data file "%s": %s', [Path, Reason]);
end;

function RequireString(const Path, Where: string; Obj: TJSONObject; const Key: string): string;
var
  V: TJSONValue;
begin
  V := Obj.GetValue(Key);
  if V = nil then
    Fail(Path, Where + ' is missing "' + Key + '"');
  if not (V is TJSONString) then
    Fail(Path, Where + ' field "' + Key + '" must be a string');
  Result := TJSONString(V).Value;
end;

function RequireInt64(const Path, Where: string; Obj: TJSONObject; const Key: string): Int64;
var
  V: TJSONValue;
  Text: string;
begin
  V := Obj.GetValue(Key);
  if V = nil then
    Fail(Path, Where + ' is missing "' + Key + '"');
  if not (V is TJSONNumber) then
    Fail(Path, Where + ' field "' + Key + '" must be a whole number');
  Text := V.ToString;
  if not TryStrToInt64(Text, Result) then
    Fail(Path, Where + ' field "' + Key + '" must be a whole number, got ' + Text);
end;

function RequireArray(const Path, Where: string; Obj: TJSONObject; const Key: string): TJSONArray;
var
  V: TJSONValue;
begin
  V := Obj.GetValue(Key);
  if V = nil then
    Fail(Path, Where + ' is missing "' + Key + '"');
  if not (V is TJSONArray) then
    Fail(Path, Where + ' field "' + Key + '" must be an array');
  Result := TJSONArray(V);
end;

function RequireObject(const Path, Where: string; Item: TJSONValue): TJSONObject;
begin
  if not (Item is TJSONObject) then
    Fail(Path, Where + ' must be an object');
  Result := TJSONObject(Item);
end;

function ReadBreak(const Path, Where: string; Obj: TJSONObject;
  PreviousMin: Integer): TPriceBreak;
var
  Min: Int64;
begin
  Min := RequireInt64(Path, Where, Obj, 'minQuantity');
  if PreviousMin = 0 then
  begin
    if Min <> 1 then
      Fail(Path, Where + ' must have a first "minQuantity" of 1, got ' + IntToStr(Min));
  end
  else if Min <= PreviousMin then
    Fail(Path, Where + ' "minQuantity" ' + IntToStr(Min) + ' must be above the previous ' +
      IntToStr(PreviousMin));
  if Min > MaxQuantity then
    Fail(Path, Where + ' "minQuantity" ' + IntToStr(Min) + ' is above ' + IntToStr(MaxQuantity));
  Result.MinQuantity := Integer(Min);
  Result.UnitPriceCents := RequireInt64(Path, Where, Obj, 'unitPriceCents');
  if (Result.UnitPriceCents < 1) or (Result.UnitPriceCents > MaxPriceCents) then
    Fail(Path, Where + ' "unitPriceCents" ' + IntToStr(Result.UnitPriceCents) +
      ' must be from 1 to ' + IntToStr(MaxPriceCents));
end;

function ReadProduct(const Path, Where: string; Obj: TJSONObject;
  const Seen: TArray<TProduct>): TProduct;
var
  Items: TJSONArray;
  I, Previous: Integer;
  P: TProduct;
  Named, ItemWhere: string;
  Available: Int64;
begin
  Result.Id := RequireString(Path, Where, Obj, 'id');
  if Result.Id = '' then
    Fail(Path, Where + ' has an empty "id"');
  for P in Seen do
    if P.Id = Result.Id then
      Fail(Path, Where + ' has a duplicate id "' + Result.Id + '"');
  Named := 'product ' + Result.Id;
  Result.Name := RequireString(Path, Named, Obj, 'name');
  if Result.Name = '' then
    Fail(Path, Named + ' has an empty "name"');
  Available := RequireInt64(Path, Named, Obj, 'availableQuantity');
  if (Available < 0) or (Available > MaxAvailableQuantity) then
    Fail(Path, Named + ' "availableQuantity" ' + IntToStr(Available) + ' must be from 0 to ' +
      IntToStr(MaxAvailableQuantity));
  Result.AvailableQuantity := Integer(Available);
  Items := RequireArray(Path, Named, Obj, 'breaks');
  if Items.Count = 0 then
    Fail(Path, Named + ' has no "breaks"');
  SetLength(Result.Breaks, Items.Count);
  Previous := 0;
  for I := 0 to Items.Count - 1 do
  begin
    ItemWhere := Named + ' break #' + IntToStr(I + 1);
    Result.Breaks[I] := ReadBreak(Path, ItemWhere, RequireObject(Path, ItemWhere, Items.Items[I]),
      Previous);
    Previous := Result.Breaks[I].MinQuantity;
  end;
end;

function LoadProducts(const Path: string): TArray<TProduct>;
var
  Text: string;
  Root: TJSONValue;
  Items: TJSONArray;
  I: Integer;
  Where: string;
begin
  try
    Text := TFile.ReadAllText(Path, TEncoding.UTF8);
  except
    on E: Exception do
      Fail(Path, 'cannot read file (' + E.Message + ')');
  end;
  try
    Root := TJSONObject.ParseJSONValue(Text);
  except
    Root := nil;
  end;
  if Root = nil then
    Fail(Path, 'not valid JSON');
  try
    if not (Root is TJSONObject) then
      Fail(Path, 'top level must be an object with a "products" array');
    Items := RequireArray(Path, 'file', TJSONObject(Root), 'products');
    SetLength(Result, Items.Count);
    for I := 0 to Items.Count - 1 do
    begin
      Where := 'product #' + IntToStr(I + 1);
      Result[I] := ReadProduct(Path, Where, RequireObject(Path, Where, Items.Items[I]),
        Copy(Result, 0, I));
    end;
  finally
    Root.Free;
  end;
end;

end.
