program CreditCheckCli;

{ Console entry point for the shared credit check cases.
  Usage: CreditCheckCli.exe --data <customers.json> --products <products.json> [--db <orders.db>]
    [--as-of <YYYY-MM-DD>] [--allow-partial] <customerId> (<orderTotal> | --line <productId> <quantity>
    [--line ...] [--original-line <productId> <quantity> ...])
  Saved orders (--db required, and only these forms open it):
    ... --db <p> [--as-of <d>] [--allow-partial] --save <customerId> --line <productId> <quantity> [--line ...]
    ... --db <p> [--as-of <d>] [--allow-partial] --amend <orderId> [--preview] --line <productId> <quantity> [--line ...]
    ... --db <p> --order <orderId>
    ... --db <p> --cancel <orderId>
    ... --db <p> --orders <customerId>   (a customer's saved orders, newest date first)
    ... --db <p> [--as-of <d>] --dispatch <orderId>   (dispatched on the as-of date)
  A plain check with --db counts that database's open orders (neither cancelled nor dispatched)
  against the customer's credit and the stock, and its dispatched orders as the customer's
  invoices and as stock gone; without --db it counts none.
  --allow-partial goes after --as-of and only with --line orders. --original-line (an amended
  order's earlier lines, at most 100) goes after the last --line and only with --line orders.
  Writes one UTF-8 JSON document (no BOM) to stdout.
  Exit codes: 0 ok, 2 INVALID_ORDER_TOTAL, INVALID_QUANTITY, UNKNOWN_PRODUCT or INVALID_AS_OF_DATE,
  3 CUSTOMER_NOT_FOUND or ORDER_NOT_FOUND, 4 any 409 answer (ORDER_CANCELLED, ORDER_DISPATCHED,
  DISPATCH_BEFORE_ORDER_DATE, NOT_ENOUGH_STOCK; the body names the code), 1 anything else (bad
  arguments, database errors). }

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  System.Classes,
  Winapi.Windows,
  Winapi.ShellAPI,
  IsoDates in 'src\IsoDates.pas',
  OverdueRules in 'src\OverdueRules.pas',
  CreditRules in 'src\CreditRules.pas',
  PricingRules in 'src\PricingRules.pas',
  StockRules in 'src\StockRules.pas',
  ProductData in 'src\ProductData.pas',
  CustomerData in 'src\CustomerData.pas',
  CreditCheckJson in 'src\CreditCheckJson.pas',
  OrderStore in 'src\OrderStore.pas',
  SavedOrders in 'src\SavedOrders.pas',
  FireDAC.ConsoleUI.Wait;

procedure WriteToHandle(Handle: THandle; const Text: string);
var
  Stream: THandleStream;
  Bytes: TBytes;
begin
  Bytes := TEncoding.UTF8.GetBytes(Text);
  if Length(Bytes) = 0 then
    Exit;
  Stream := THandleStream.Create(Handle);
  try
    Stream.WriteBuffer(Bytes[0], Length(Bytes));
  finally
    Stream.Free;
  end;
end;

procedure WriteUtf8(const Json: string);
begin
  WriteToHandle(GetStdHandle(STD_OUTPUT_HANDLE), Json);
end;

procedure WriteErr(const Msg: string);
begin
  WriteToHandle(GetStdHandle(STD_ERROR_HANDLE), Msg + #13#10);
end;

type
  TArgvArray = array[0..1023] of PWideChar;
  PArgvArray = ^TArgvArray;

// System.ParamStr drops empty arguments (CC-18 passes an empty order total), so the
// command line is split with CommandLineToArgvW, which keeps them. Index 0 is the exe.
function GetArguments: TArray<string>;
var
  Argv: PArgvArray;
  Count, I: Integer;
begin
  Argv := PArgvArray(CommandLineToArgvW(GetCommandLineW, Count));
  if Argv = nil then
    RaiseLastOSError;
  try
    SetLength(Result, Count);
    for I := 0 to Count - 1 do
      Result[I] := Argv[I];
  finally
    LocalFree(HLOCAL(Argv));
  end;
end;

const
  Usage = 'Usage: CreditCheckCli.exe --data <customers.json> --products <products.json> ' +
    '[--db <orders.db>] [--as-of <YYYY-MM-DD>] [--allow-partial] <customerId> (<orderTotal> | --line <productId> <quantity> [--line ...] ' +
    '[--original-line <productId> <quantity> ...]) | ' +
    '... --db <orders.db> [--as-of <d>] [--allow-partial] (--save <customerId> | --amend <orderId> [--preview]) --line <productId> <quantity> [--line ...] | ' +
    '... --db <orders.db> (--order <orderId> | --cancel <orderId> | --orders <customerId>) | ' +
    '... --db <orders.db> [--as-of <d>] --dispatch <orderId>';
  MaxLines = 100;

type
  TCliMode = (cmCheck, cmSave, cmAmend, cmRead, cmCancel, cmList, cmDispatch);

  TCliRequest = record
    DataPath, ProductsPath, AsOfText, CustomerId, TotalText, DbPath, OrderIdText: string;
    HasAsOf, HasLines, AllowPartial, HasDb, Preview: Boolean;
    Mode: TCliMode;
    Lines, OriginalLines: TArray<TOrderLineInput>;
  end;

// Positional parse. Each --line and --original-line takes the next two arguments verbatim, even '' or '-1'.
function TryParseArguments(const Args: TArray<string>; out Req: TCliRequest): Boolean;
var
  I, N: Integer;
begin
  Result := False;
  Req := Default(TCliRequest);
  N := Length(Args);
  I := 1;
  if (N < I + 4) or (Args[I] <> '--data') or (Args[I + 2] <> '--products') then
    Exit;
  Req.DataPath := Args[I + 1];
  Req.ProductsPath := Args[I + 3];
  Inc(I, 4);
  if (N >= I + 2) and (Args[I] = '--db') then
  begin
    Req.HasDb := True;
    Req.DbPath := Args[I + 1];
    Inc(I, 2);
  end;
  if (N >= I + 1) and ((Args[I] = '--order') or (Args[I] = '--cancel') or (Args[I] = '--orders')) then
  begin
    // --order, --cancel and --orders are the last option pair: nothing before it but --db, nothing after its value.
    if not Req.HasDb or (N <> I + 2) then
      Exit;
    if Args[I] = '--orders' then
    begin
      Req.Mode := cmList;
      Req.CustomerId := Args[I + 1];
      Exit(True);
    end;
    if Args[I] = '--order' then
      Req.Mode := cmRead
    else
      Req.Mode := cmCancel;
    Req.OrderIdText := Args[I + 1];
    Exit(True);
  end;
  if (N >= I + 2) and (Args[I] = '--as-of') then
  begin
    Req.HasAsOf := True;
    Req.AsOfText := Args[I + 1];
    Inc(I, 2);
  end;
  if (N >= I + 1) and (Args[I] = '--dispatch') then
  begin
    // --dispatch is the last option pair: nothing before it but --db and --as-of, nothing after its value.
    if not Req.HasDb or (N <> I + 2) then
      Exit;
    Req.Mode := cmDispatch;
    Req.OrderIdText := Args[I + 1];
    Exit(True);
  end;
  if (N >= I + 1) and (Args[I] = '--allow-partial') then
  begin
    Req.AllowPartial := True;
    Inc(I);
  end;
  if N < I + 2 then
    Exit;
  if (Args[I] = '--save') or (Args[I] = '--amend') then
  begin
    // --preview is only valid straight after --amend <orderId>, never as an id; --orders and --dispatch never take a customer's place.
    if not Req.HasDb or (Args[I + 1] = '--preview') or (Args[I + 1] = '--orders') or (Args[I + 1] = '--dispatch') then
      Exit;
    if Args[I] = '--save' then
    begin
      Req.Mode := cmSave;
      Req.CustomerId := Args[I + 1];
    end
    else
    begin
      Req.Mode := cmAmend;
      Req.OrderIdText := Args[I + 1];
    end;
    Inc(I, 2);
    if (Req.Mode = cmAmend) and (N >= I + 1) and (Args[I] = '--preview') then
    begin
      Req.Preview := True;
      Inc(I);
    end;
    if (N < I + 3) or (Args[I] <> '--line') then
      Exit;
  end
  else if (Args[I] = '--order') or (Args[I] = '--cancel') or (Args[I] = '--orders') or (Args[I] = '--preview') or (Args[I] = '--dispatch') then
    Exit
  else
  begin
    Req.CustomerId := Args[I];
    Inc(I);
  end;
  if Args[I] <> '--line' then
  begin
    if (N <> I + 1) or Req.AllowPartial or (Args[I] = '--original-line') or (Args[I] = '--preview') or (Args[I] = '--orders') or (Args[I] = '--dispatch') then
      Exit;
    Req.TotalText := Args[I];
    Exit(True);
  end;
  Req.HasLines := True;
  while I < N do
  begin
    if N < I + 3 then
      Exit(False);
    if (Args[I] = '--line') and (Length(Req.OriginalLines) = 0) then
    begin
      if Length(Req.Lines) >= MaxLines then
        Exit(False);
      SetLength(Req.Lines, Length(Req.Lines) + 1);
      Req.Lines[High(Req.Lines)].ProductId := Args[I + 1];
      Req.Lines[High(Req.Lines)].QuantityText := Args[I + 2];
    end
    else if (Args[I] = '--original-line') and (Req.Mode = cmCheck) then
    begin
      if Length(Req.OriginalLines) >= MaxLines then
        Exit(False);
      SetLength(Req.OriginalLines, Length(Req.OriginalLines) + 1);
      Req.OriginalLines[High(Req.OriginalLines)].ProductId := Args[I + 1];
      Req.OriginalLines[High(Req.OriginalLines)].QuantityText := Args[I + 2];
    end
    else
      Exit(False);
    Inc(I, 3);
  end;
  Result := True;
end;

function PricingErrorOutput(const Priced: TPricingResult; const Prefix: string): Integer;
begin
  case Priced.Error of
    peInvalidQuantity:
      WriteUtf8(ErrorToJson('INVALID_QUANTITY', Prefix + ' ' + IntToStr(Priced.ErrorLine) +
        ': quantity must be a whole number from 1 to 9999, and lines for the same product ' +
        'must add up to 9999 or less.'));
    peUnknownProduct:
      WriteUtf8(ErrorToJson('UNKNOWN_PRODUCT', Prefix + ' ' + IntToStr(Priced.ErrorLine) +
        ': no product with that id.'));
  else
    WriteUtf8(ErrorToJson('INVALID_ORDER_TOTAL',
      'Order total must not be more than $999,999,999.99.'));
  end;
  Result := 2;
end;

function RunSaved(const Req: TCliRequest; const Customers: TArray<TCustomer>;
  const Products: TArray<TProduct>): Integer;
var
  AsOf: TIsoDate;
  Customer: TCustomer;
  Priced: TPricingResult;
  OrderId: Int64;
  Stored: TStoredOrder;
  Store: TOrderStore;
  Listed: TArray<TListedOrder>;
  Message: string;

  function OrderNotFound: Integer;
  begin
    WriteUtf8(ErrorToJson('ORDER_NOT_FOUND', 'No saved order with that number.'));
    Result := 3;
  end;

  function OrderCancelled: Integer;
  begin
    WriteUtf8(ErrorToJson('ORDER_CANCELLED', 'That order is cancelled.'));
    Result := 4;
  end;

  function OrderDispatched: Integer;
  begin
    WriteUtf8(ErrorToJson('ORDER_DISPATCHED', 'That order is dispatched.'));
    Result := 4;
  end;

  function InvalidAsOfDate: Integer;
  begin
    WriteUtf8(ErrorToJson('INVALID_AS_OF_DATE',
      'As-of date must be a real calendar date written YYYY-MM-DD, for example 2026-12-01.'));
    Result := 2;
  end;

begin
  if Req.Mode = cmList then
  begin
    if not TryFindCustomer(Customers, Req.CustomerId, Customer) then
    begin
      WriteUtf8(ErrorToJson('CUSTOMER_NOT_FOUND', 'No customer with id "' + Req.CustomerId + '".'));
      Exit(3);
    end;
    Store := TOrderStore.Create(Req.DbPath);
    try
      Listed := Store.ListOrders(Customer.Id);
    finally
      Store.Free;
    end;
    WriteUtf8(ListedOrdersToJson(Listed));
    Exit(0);
  end;

  if Req.Mode = cmCancel then
  begin
    if not TryParseOrderId(Req.OrderIdText, OrderId) then
      Exit(OrderNotFound);
    Store := TOrderStore.Create(Req.DbPath);
    try
      case Store.CancelOrder(OrderId, Stored) of
        crNotFound: Exit(OrderNotFound);
        crAlreadyCancelled: Exit(OrderCancelled);
        crDispatched: Exit(OrderDispatched);
      end;
    finally
      Store.Free;
    end;
    WriteUtf8(StoredOrderToJson(Stored));
    Exit(0);
  end;

  if Req.Mode = cmRead then
  begin
    if not TryParseOrderId(Req.OrderIdText, OrderId) then
      Exit(OrderNotFound);
    Store := TOrderStore.Create(Req.DbPath);
    try
      if not Store.TryLoadOrder(OrderId, Stored) then
        Exit(OrderNotFound);
    finally
      Store.Free;
    end;
    WriteUtf8(StoredOrderToJson(Stored));
    Exit(0);
  end;

  if Req.Mode = cmDispatch then
  begin
    // The dispatch date is the as-of date, defaulting as a save's does.
    if not Req.HasAsOf then
      AsOf := TodayUtc
    else if not TryParseIsoDate(Req.AsOfText, AsOf) then
      Exit(InvalidAsOfDate);
    if not TryParseOrderId(Req.OrderIdText, OrderId) then
      Exit(OrderNotFound);
    Store := TOrderStore.Create(Req.DbPath);
    try
      case DispatchSavedOrder(Store, OrderId, Products, AsOf, Stored, Message) of
        drNotFound: Exit(OrderNotFound);
        drCancelled: Exit(OrderCancelled);
        drAlreadyDispatched: Exit(OrderDispatched);
        drBeforeOrderDate:
          begin
            WriteUtf8(ErrorToJson('DISPATCH_BEFORE_ORDER_DATE', Message));
            Exit(4);
          end;
        drNotEnoughStock:
          begin
            WriteUtf8(ErrorToJson('NOT_ENOUGH_STOCK', Message));
            Exit(4);
          end;
      end;
    finally
      Store.Free;
    end;
    WriteUtf8(StoredOrderToJson(Stored));
    Exit(0);
  end;

  Priced := PriceOrder(Products, Req.Lines);
  if Priced.Error <> peNone then
    Exit(PricingErrorOutput(Priced, 'Line'));
  if Req.HasAsOf then
  begin
    if not TryParseIsoDate(Req.AsOfText, AsOf) then
      Exit(InvalidAsOfDate);
  end
  else
    AsOf := TodayUtc;

  if Req.Mode = cmSave then
  begin
    if not TryFindCustomer(Customers, Req.CustomerId, Customer) then
    begin
      WriteUtf8(ErrorToJson('CUSTOMER_NOT_FOUND', 'No customer with id "' + Req.CustomerId + '".'));
      Exit(3);
    end;
    Store := TOrderStore.Create(Req.DbPath);
    try
      WriteUtf8(OutcomeToJson(SaveCheckedOrder(Store, Customer, Products, Priced, AsOf,
        Req.AllowPartial), True));
    finally
      Store.Free;
    end;
    Exit(0);
  end;

  if not TryParseOrderId(Req.OrderIdText, OrderId) then
    Exit(OrderNotFound);
  Store := TOrderStore.Create(Req.DbPath);
  try
    if not Store.TryLoadOrder(OrderId, Stored) then
      Exit(OrderNotFound);
    if not TryFindCustomer(Customers, Stored.CustomerId, Customer) then
    begin
      WriteUtf8(ErrorToJson('CUSTOMER_NOT_FOUND', 'No customer with id "' + Stored.CustomerId + '".'));
      Exit(3);
    end;
    if Stored.Cancelled then
      Exit(OrderCancelled);
    if Stored.DispatchDate <> '' then
      Exit(OrderDispatched);
    try
      if Req.Preview then
        WriteUtf8(OutcomeToJson(PreviewAmendment(Store, Stored, Customer, Products, Priced, AsOf,
          Req.AllowPartial), False))
      else
        WriteUtf8(OutcomeToJson(AmendSavedOrder(Store, Stored, Customer, Products, Priced, AsOf,
          Req.AllowPartial), False));
    except
      on EStoredOrderCancelled do
        Exit(OrderCancelled);
      on EStoredOrderDispatched do
        Exit(OrderDispatched);
      on EStoredOrderNotFound do
        Exit(OrderNotFound);
    end;
  finally
    Store.Free;
  end;
  Result := 0;
end;

function Run: Integer;
var
  Req: TCliRequest;
  AsOf: TIsoDate;
  Customers: TArray<TCustomer>;
  Products: TArray<TProduct>;
  Customer: TCustomer;
  TotalCents: Int64;
  Priced, OriginalPriced: TPricingResult;
  Store: TOrderStore;
  Open: TOpenOrders;
begin
  if not TryParseArguments(GetArguments, Req) then
  begin
    WriteErr(Usage);
    Exit(1);
  end;

  try
    Customers := LoadCustomers(Req.DataPath);
    Products := LoadProducts(Req.ProductsPath);
  except
    on E: Exception do
    begin
      WriteErr(E.Message);
      Exit(1);
    end;
  end;

  if Req.Mode <> cmCheck then
    Exit(RunSaved(Req, Customers, Products));

  TotalCents := 0;
  if Req.HasLines then
  begin
    Priced := PriceOrder(Products, Req.Lines);
    if Priced.Error <> peNone then
      Exit(PricingErrorOutput(Priced, 'Line'));
    if Length(Req.OriginalLines) > 0 then
    begin
      OriginalPriced := PriceOrder(Products, Req.OriginalLines);
      if OriginalPriced.Error <> peNone then
        Exit(PricingErrorOutput(OriginalPriced, 'Original line'));
    end;
  end
  else if not TryParseOrderTotal(Req.TotalText, TotalCents) then
  begin
    WriteUtf8(ErrorToJson('INVALID_ORDER_TOTAL',
      'Order total must be a positive amount with at most 9 digits and 2 decimals, for example 2500.01.'));
    Exit(2);
  end;

  if Req.HasAsOf then
  begin
    if not TryParseIsoDate(Req.AsOfText, AsOf) then
    begin
      WriteUtf8(ErrorToJson('INVALID_AS_OF_DATE',
        'As-of date must be a real calendar date written YYYY-MM-DD, for example 2026-12-01.'));
      Exit(2);
    end;
  end
  else
    AsOf := TodayUtc;

  if not TryFindCustomer(Customers, Req.CustomerId, Customer) then
  begin
    WriteUtf8(ErrorToJson('CUSTOMER_NOT_FOUND', 'No customer with id "' + Req.CustomerId + '".'));
    Exit(3);
  end;

  Store := nil;
  try
    if Req.HasDb then
      Store := TOrderStore.Create(Req.DbPath);
    Open := OpenOrdersFor(Store, Customer.Id);
  finally
    Store.Free;
  end;

  if Req.HasLines and (Length(Req.OriginalLines) > 0) then
    WriteUtf8(ResultToJson(CheckAmendedOrder(Customer, Products, Priced, OriginalPriced, AsOf,
      Req.AllowPartial, Open)))
  else if Req.HasLines then
    WriteUtf8(ResultToJson(CheckPricedOrder(Customer, Products, Priced, AsOf, Req.AllowPartial,
      Open)))
  else
    WriteUtf8(ResultToJson(CheckCredit(Customer, TotalCents, AsOf, Open)));
  Result := 0;
end;

begin
  ExitCode := 1;
  try
    ExitCode := Run;
  except
    on E: Exception do
    begin
      WriteErr(E.ClassName + ': ' + E.Message);
      ExitCode := 1;
    end;
  end;
end.
