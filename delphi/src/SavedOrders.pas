unit SavedOrders;

{ The save/amend layer over the credit checks: an order is stored only when the check
  approves it. Save and amend each run in one write transaction (BEGIN IMMEDIATE) that
  re-loads the order (amend), reads the open orders, runs the check and writes when it
  approves, so a second writer waits and then counts the first writer's order. A preview
  of an amendment runs the same transaction and check but rolls back, so it never writes. }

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
/// the order is cancelled, EStoredOrderNotFound when it is gone, and EStoredOrderUnpriced when
/// the stored lines cannot be priced.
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

implementation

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

end.
