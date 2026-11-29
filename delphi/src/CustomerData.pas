unit CustomerData;

{ Loads customers.json. Strict: any missing field, wrong type or unknown status raises
  ECustomerDataError with the file path and the reason. }

interface

uses
  System.SysUtils,
  CreditRules;

type
  ECustomerDataError = class(Exception);

function LoadCustomers(const Path: string): TArray<TCustomer>;
function TryFindCustomer(const Customers: TArray<TCustomer>; const Id: string;
  out Customer: TCustomer): Boolean;
/// Walks up from StartDir looking for data\customers.json; '' if none.
function FindDefaultDataPath(const StartDir: string): string;

implementation

uses
  System.Classes,
  System.IOUtils,
  System.JSON,
  IsoDates;

procedure Fail(const Path, Reason: string);
begin
  raise ECustomerDataError.CreateFmt('Cannot use customer data file "%s": %s', [Path, Reason]);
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

function RequireCents(const Path, Where: string; Obj: TJSONObject; const Key: string): Int64;
var
  V: TJSONValue;
  Text: string;
begin
  V := Obj.GetValue(Key);
  if V = nil then
    Fail(Path, Where + ' is missing "' + Key + '"');
  if not (V is TJSONNumber) then
    Fail(Path, Where + ' field "' + Key + '" must be a whole number of cents');
  Text := V.ToString;
  if not TryStrToInt64(Text, Result) then
    Fail(Path, Where + ' field "' + Key + '" must be a whole number of cents, got ' + Text);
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

function ReadInvoice(const Path, Where: string; Obj: TJSONObject): TInvoice;
var
  Status, DueText: string;
begin
  Result.Id := RequireString(Path, Where, Obj, 'id');
  Result.AmountCents := RequireCents(Path, Where, Obj, 'amountCents');
  if Result.AmountCents < 0 then
    Fail(Path, Where + ' (' + Result.Id + ') has a negative "amountCents"');
  Status := RequireString(Path, Where, Obj, 'status');
  DueText := RequireString(Path, Where + ' (' + Result.Id + ')', Obj, 'dueDate');
  if not TryParseIsoDate(DueText, Result.DueDate) then
    Fail(Path, Where + ' (' + Result.Id + ') has an invalid "dueDate" "' + DueText +
      '" (expected YYYY-MM-DD)');
  if Status = 'open' then
    Result.Status := isOpen
  else if Status = 'cancelled' then
    Result.Status := isCancelled
  else
    Fail(Path, Where + ' has unknown invoice status "' + Status + '" (expected open or cancelled)');
end;

function ReadPayment(const Path, Where: string; Obj: TJSONObject): TPayment;
var
  Status: string;
begin
  Result.Id := RequireString(Path, Where, Obj, 'id');
  Result.AmountCents := RequireCents(Path, Where, Obj, 'amountCents');
  if Result.AmountCents < 0 then
    Fail(Path, Where + ' (' + Result.Id + ') has a negative "amountCents"');
  Status := RequireString(Path, Where, Obj, 'status');
  if Status = 'cleared' then
    Result.Status := psCleared
  else if Status = 'pending' then
    Result.Status := psPending
  else
    Fail(Path, Where + ' has unknown payment status "' + Status + '" (expected cleared or pending)');
end;

function ReadCustomer(const Path, Where: string; Obj: TJSONObject): TCustomer;
var
  Items: TJSONArray;
  I: Integer;
  ItemWhere: string;
begin
  Result.Id := RequireString(Path, Where, Obj, 'id');
  Result.Name := RequireString(Path, Where, Obj, 'name');
  Result.CreditLimitCents := RequireCents(Path, Where, Obj, 'creditLimitCents');
  Items := RequireArray(Path, Where, Obj, 'invoices');
  SetLength(Result.Invoices, Items.Count);
  for I := 0 to Items.Count - 1 do
  begin
    ItemWhere := Where + ' invoice #' + IntToStr(I + 1);
    Result.Invoices[I] := ReadInvoice(Path, ItemWhere, RequireObject(Path, ItemWhere, Items.Items[I]));
  end;
  Items := RequireArray(Path, Where, Obj, 'payments');
  SetLength(Result.Payments, Items.Count);
  for I := 0 to Items.Count - 1 do
  begin
    ItemWhere := Where + ' payment #' + IntToStr(I + 1);
    Result.Payments[I] := ReadPayment(Path, ItemWhere, RequireObject(Path, ItemWhere, Items.Items[I]));
  end;
end;

function LoadCustomers(const Path: string): TArray<TCustomer>;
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
      Fail(Path, 'top level must be an object with a "customers" array');
    Items := RequireArray(Path, 'file', TJSONObject(Root), 'customers');
    SetLength(Result, Items.Count);
    for I := 0 to Items.Count - 1 do
    begin
      Where := 'customer #' + IntToStr(I + 1);
      Result[I] := ReadCustomer(Path, Where, RequireObject(Path, Where, Items.Items[I]));
    end;
  finally
    Root.Free;
  end;
end;

function TryFindCustomer(const Customers: TArray<TCustomer>; const Id: string;
  out Customer: TCustomer): Boolean;
var
  C: TCustomer;
begin
  for C in Customers do
    if C.Id = Id then
    begin
      Customer := C;
      Exit(True);
    end;
  Customer := Default(TCustomer);
  Result := False;
end;

function FindDefaultDataPath(const StartDir: string): string;
var
  Dir, Parent, Candidate: string;
begin
  Dir := ExcludeTrailingPathDelimiter(ExpandFileName(StartDir));
  while Dir <> '' do
  begin
    Candidate := TPath.Combine(TPath.Combine(Dir, 'data'), 'customers.json');
    if TFile.Exists(Candidate) then
      Exit(Candidate);
    Parent := ExcludeTrailingPathDelimiter(TPath.GetDirectoryName(Dir));
    if (Parent = '') or (Parent = Dir) then
      Break;
    Dir := Parent;
  end;
  Result := '';
end;

end.
