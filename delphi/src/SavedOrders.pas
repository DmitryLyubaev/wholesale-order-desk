unit SavedOrders;

{ The save/amend layer over the credit checks: an order is stored only when the check
  approves it. }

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

  TOrderOutcome = record
    Saved: Boolean;
    /// 0 for a held save.
    OrderId: Int64;
    Result: TCreditCheckResult;
  end;

/// CheckPricedOrder, then stores the order when the decision is approve.
function SaveCheckedOrder(Store: TOrderStore; const Customer: TCustomer;
  const Products: TArray<TProduct>; const Priced: TPricingResult; const AsOf: TIsoDate;
  AllowPartial: Boolean): TOrderOutcome;
/// Prices the stored lines as the original, runs CheckAmendedOrder on the amendment, and
/// replaces the stored lines and total when the decision is approve. Raises
/// EStoredOrderUnpriced, changing nothing, when the stored lines cannot be priced.
function AmendSavedOrder(Store: TOrderStore; const Order: TStoredOrder;
  const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult;
  const AsOf: TIsoDate; AllowPartial: Boolean): TOrderOutcome;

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
  Result.Result := CheckPricedOrder(Customer, Products, Priced, AsOf, AllowPartial);
  Result.Saved := Result.Result.Decision = dcApprove;
  Result.OrderId := 0;
  if Result.Saved then
    Result.OrderId := Store.SaveOrder(Customer.Id, Result.Result.OrderTotalCents,
      ToStoredLines(Result.Result));
end;

function AmendSavedOrder(Store: TOrderStore; const Order: TStoredOrder;
  const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult;
  const AsOf: TIsoDate; AllowPartial: Boolean): TOrderOutcome;
var
  Original: TArray<TOrderLineInput>;
  OriginalPriced: TPricingResult;
  I: Integer;
begin
  SetLength(Original, Length(Order.Lines));
  for I := 0 to High(Order.Lines) do
  begin
    Original[I].ProductId := Order.Lines[I].ProductId;
    Original[I].QuantityText := IntToStr(Order.Lines[I].Quantity);
  end;
  OriginalPriced := PriceOrder(Products, Original);
  if OriginalPriced.Error <> peNone then
    raise EStoredOrderUnpriced.CreateFmt(
      'Stored order %d cannot be priced: line %d no longer matches the catalogue.',
      [Order.OrderId, OriginalPriced.ErrorLine]);
  Result.Result := CheckAmendedOrder(Customer, Products, Priced, OriginalPriced, AsOf,
    AllowPartial);
  Result.Saved := Result.Result.Decision = dcApprove;
  Result.OrderId := Order.OrderId;
  if Result.Saved then
    Store.ReplaceOrder(Order.OrderId, Result.Result.OrderTotalCents,
      ToStoredLines(Result.Result));
end;

end.
