unit SavedOrders;

{ The save/amend layer over the credit checks: an order is stored only when the check
  approves it. Save and amend each run in one write transaction (BEGIN IMMEDIATE) that
  re-loads the order (amend), reads the open orders, runs the check and writes when it
  approves, so a second writer waits and then counts the first writer's order. A preview
  of an amendment runs the same transaction and check but rolls back, so it never writes. A
  dispatch runs its own write transaction that re-loads the order and reads the dispatched
  quantities under the write lock, so two dispatches cannot together ship more than the stock. }

interface

uses
  System.SysUtils,
  IsoDates,
  PricingRules,
  CreditRules,
  OrderStore;

type
  /// Raised when a stored order's lines can no longer be priced (a stored product has left
  /// the catalogue): the C#/Rust STORAGE_ERROR. Nothing is stored.
  EStoredOrderUnpriced = class(Exception);
  /// Raised when the order being amended is cancelled: ORDER_CANCELLED. Nothing is stored.
  EStoredOrderCancelled = class(Exception);
  /// Raised when the order being amended is no longer stored (the store was reset after it
  /// was loaded): ORDER_NOT_FOUND. Nothing is stored.
  EStoredOrderNotFound = class(Exception);
  /// Raised when the order being amended is dispatched: ORDER_DISPATCHED. Nothing is stored.
  EStoredOrderDispatched = class(Exception);

  /// drNotFound ORDER_NOT_FOUND, drCancelled ORDER_CANCELLED, drAlreadyDispatched
  /// ORDER_DISPATCHED, drBeforeOrderDate DISPATCH_BEFORE_ORDER_DATE, drNotEnoughStock
  /// NOT_ENOUGH_STOCK.
  TDispatchResult = (drDispatched, drNotFound, drCancelled, drAlreadyDispatched,
    drBeforeOrderDate, drNotEnoughStock);

  TOrderOutcome = record
    Saved: Boolean;
    /// 0 for a held save.
    OrderId: Int64;
    Result: TCreditCheckResult;
  end;

/// CheckPricedOrder counting the customer's open orders, then stores the order when the
/// decision is approve.
function SaveCheckedOrder(Store: TOrderStore; const Customer: TCustomer;
  const Products: TArray<TProduct>; const Priced: TPricingResult; const AsOf: TIsoDate;
  AllowPartial: Boolean): TOrderOutcome;
/// Re-loads the order, prices its stored lines as the original, runs CheckAmendedOrder on the
/// amendment counting the open orders other than this one, and replaces the stored lines and
/// total when the decision is approve. Raises, changing nothing, EStoredOrderCancelled when
/// the order is cancelled, EStoredOrderDispatched when it is dispatched, EStoredOrderNotFound
/// when it is gone, and EStoredOrderUnpriced when the stored lines cannot be priced.
function AmendSavedOrder(Store: TOrderStore; const Order: TStoredOrder;
  const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult;
  const AsOf: TIsoDate; AllowPartial: Boolean): TOrderOutcome;
/// The result AmendSavedOrder would give right now, without writing: the same transaction and
/// check, rolled back. Saved is always False and OrderId is Order.OrderId. Raises exactly as
/// AmendSavedOrder does.
function PreviewAmendment(Store: TOrderStore; const Order: TStoredOrder;
  const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult;
  const AsOf: TIsoDate; AllowPartial: Boolean): TOrderOutcome;
/// The open orders a plain check of CustomerId counts (read without a write transaction);
/// NoOpenOrders when there is no store.
function OpenOrdersFor(Store: TOrderStore; const CustomerId: string): TOpenOrders;
/// Dispatches the whole stored order on DispatchDate in one write transaction: re-loads it,
/// refuses it when it is not stored, cancelled, already dispatched, dated after DispatchDate
/// (an undated order is never refused for its date), or when for some product the order's
/// quantity (summed over its lines) is more than the catalogue's less every dispatched
/// quantity; otherwise records the dispatch. Order is the stored order as it now stands
/// (empty for drNotFound). Message is the refusal's error message, '' for drDispatched.
function DispatchSavedOrder(Store: TOrderStore; OrderId: Int64;
  const Products: TArray<TProduct>; const DispatchDate: TIsoDate; out Order: TStoredOrder;
  out Message: string): TDispatchResult;
/// The customer with its dispatched orders among its invoices, so BalanceOwedCents gives what
/// the checks count as owed (read without a write transaction); the customer unchanged when
/// there is no store.
function CustomerWithDispatches(Store: TOrderStore; const Customer: TCustomer): TCustomer;

implementation

uses
  System.StrUtils,
  System.Generics.Collections,
  System.Generics.Defaults;

/// One stored line per request line, in order (split lines stay split).
function ToStoredLines(const Check: TCreditCheckResult): TArray<TStoredLine>;
var
  I: Integer;
begin
  SetLength(Result, Length(Check.Lines));
  for I := 0 to High(Check.Lines) do
  begin
    Result[I].ProductId := Check.Lines[I].ProductId;
    Result[I].Quantity := Check.Lines[I].Quantity;
  end;
end;

function SaveCheckedOrder(Store: TOrderStore; const Customer: TCustomer;
  const Products: TArray<TProduct>; const Priced: TPricingResult; const AsOf: TIsoDate;
  AllowPartial: Boolean): TOrderOutcome;
begin
  Store.StartWrite;
  try
    Result.Result := CheckPricedOrder(Customer, Products, Priced, AsOf, AllowPartial,
      Store.OpenOrders(Customer.Id, 0));
    Result.Saved := Result.Result.Decision = dcApprove;
    Result.OrderId := 0;
    if Result.Saved then
      Result.OrderId := Store.SaveOrder(Customer.Id, Result.Result.OrderTotalCents,
        ToStoredLines(Result.Result), IsoDateText(AsOf));
    Store.CommitWrite;
  except
    Store.RollbackWrite;
    raise;
  end;
end;

/// Shared by AmendSavedOrder (Write) and PreviewAmendment (not Write).
function RunAmendment(Store: TOrderStore; const Order: TStoredOrder;
  const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult;
  const AsOf: TIsoDate; AllowPartial, Write: Boolean): TOrderOutcome;
var
  Stored: TStoredOrder;
  Original: TArray<TOrderLineInput>;
  OriginalPriced: TPricingResult;
  I: Integer;
begin
  Store.StartWrite;
  try
    if not Store.TryLoadOrder(Order.OrderId, Stored) then
      raise EStoredOrderNotFound.CreateFmt('Order %d is not stored.', [Order.OrderId]);
    if Stored.Cancelled then
      raise EStoredOrderCancelled.CreateFmt('Order %d is cancelled.', [Order.OrderId]);
    if Stored.DispatchDate <> '' then
      raise EStoredOrderDispatched.CreateFmt('Order %d is dispatched.', [Order.OrderId]);
    SetLength(Original, Length(Stored.Lines));
    for I := 0 to High(Stored.Lines) do
    begin
      Original[I].ProductId := Stored.Lines[I].ProductId;
      Original[I].QuantityText := IntToStr(Stored.Lines[I].Quantity);
    end;
    OriginalPriced := PriceOrder(Products, Original);
    if OriginalPriced.Error <> peNone then
      raise EStoredOrderUnpriced.CreateFmt(
        'Stored order %d cannot be priced: line %d no longer matches the catalogue.',
        [Order.OrderId, OriginalPriced.ErrorLine]);
    Result.Result := CheckAmendedOrder(Customer, Products, Priced, OriginalPriced, AsOf,
      AllowPartial, Store.OpenOrders(Customer.Id, Order.OrderId));
    Result.Saved := Write and (Result.Result.Decision = dcApprove);
    Result.OrderId := Order.OrderId;
    if Result.Saved then
      Store.ReplaceOrder(Order.OrderId, Result.Result.OrderTotalCents,
        ToStoredLines(Result.Result));
    if Write then
      Store.CommitWrite
    else
      Store.RollbackWrite;
  except
    Store.RollbackWrite;
    raise;
  end;
end;

function AmendSavedOrder(Store: TOrderStore; const Order: TStoredOrder;
  const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult;
  const AsOf: TIsoDate; AllowPartial: Boolean): TOrderOutcome;
begin
  Result := RunAmendment(Store, Order, Customer, Products, Priced, AsOf, AllowPartial, True);
end;

function PreviewAmendment(Store: TOrderStore; const Order: TStoredOrder;
  const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult;
  const AsOf: TIsoDate; AllowPartial: Boolean): TOrderOutcome;
begin
  Result := RunAmendment(Store, Order, Customer, Products, Priced, AsOf, AllowPartial, False);
end;

function OpenOrdersFor(Store: TOrderStore; const CustomerId: string): TOpenOrders;
begin
  if Store = nil then
    Result := NoOpenOrders
  else
    Result := Store.OpenOrders(CustomerId, 0);
end;

// The catalogue's available quantity of a product; 0 when it has left the catalogue.
function CatalogueQuantity(const Products: TArray<TProduct>; const ProductId: string): Integer;
var
  P: TProduct;
begin
  Result := 0;
  for P in Products do
    if P.Id = ProductId then
      Exit(P.AvailableQuantity);
end;

// The first product of the order, in product id order, whose quantity (summed over the
// order's lines) is more than the stock on hand: the catalogue's less every dispatched
// quantity. False when the stock covers the whole order.
function TryFindShortProduct(const Order: TStoredOrder; const Products: TArray<TProduct>;
  const Dispatched: TArray<TOpenQuantity>; out ProductId: string;
  out Ordered, OnHand: Integer): Boolean;
var
  Ids: TArray<string>;
  Line: TStoredLine;
  Q: TOpenQuantity;
  Id: string;
begin
  Ids := nil;
  for Line in Order.Lines do
    if IndexStr(Line.ProductId, Ids) < 0 then
      Ids := Ids + [Line.ProductId];
  TArray.Sort<string>(Ids, TComparer<string>.Construct(
    function(const A, B: string): Integer
    begin
      Result := CompareStr(A, B);
    end));
  for Id in Ids do
  begin
    Ordered := 0;
    for Line in Order.Lines do
      if Line.ProductId = Id then
        Inc(Ordered, Line.Quantity);
    OnHand := CatalogueQuantity(Products, Id);
    for Q in Dispatched do
      if Q.ProductId = Id then
        Dec(OnHand, Q.Quantity);
    if OnHand < 0 then
      OnHand := 0;
    if Ordered > OnHand then
    begin
      ProductId := Id;
      Exit(True);
    end;
  end;
  ProductId := '';
  Ordered := 0;
  OnHand := 0;
  Result := False;
end;

function DispatchSavedOrder(Store: TOrderStore; OrderId: Int64;
  const Products: TArray<TProduct>; const DispatchDate: TIsoDate; out Order: TStoredOrder;
  out Message: string): TDispatchResult;
var
  DateText, ShortId: string;
  Ordered, OnHand: Integer;
begin
  Message := '';
  DateText := IsoDateText(DispatchDate);
  Store.StartWrite;
  try
    if not Store.TryLoadOrder(OrderId, Order) then
    begin
      Result := drNotFound;
      Message := 'No saved order with that number.';
    end
    else if Order.Cancelled then
    begin
      Result := drCancelled;
      Message := 'That order is cancelled.';
    end
    else if Order.DispatchDate <> '' then
    begin
      Result := drAlreadyDispatched;
      Message := 'That order is dispatched.';
    end
    // Both dates are YYYY-MM-DD with a four-digit year, so text order is date order.
    else if (Order.OrderDate <> '') and (CompareStr(DateText, Order.OrderDate) < 0) then
    begin
      Result := drBeforeOrderDate;
      Message := 'The dispatch date is before the order date.';
    end
    else if TryFindShortProduct(Order, Products,
      Store.OpenOrders(Order.CustomerId, 0).DispatchedQuantities, ShortId, Ordered, OnHand) then
    begin
      Result := drNotEnoughStock;
      Message := Format('Not enough stock to dispatch order %d: %s (%d ordered, %d on hand).',
        [OrderId, ShortId, Ordered, OnHand]);
    end
    else
    begin
      Store.MarkDispatched(OrderId, DateText);
      Order.DispatchDate := DateText;
      Result := drDispatched;
    end;
    if Result = drDispatched then
      Store.CommitWrite
    else
      Store.RollbackWrite;
  except
    Store.RollbackWrite;
    raise;
  end;
end;

function CustomerWithDispatches(Store: TOrderStore; const Customer: TCustomer): TCustomer;
begin
  if Store = nil then
    Result := Customer
  else
    Result := WithDispatchedInvoices(Customer, Store.OpenOrders(Customer.Id, 0));
end;

end.
