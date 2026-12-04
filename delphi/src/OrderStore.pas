unit OrderStore;

{ SQLite store for saved orders (FireDAC, static SQLite). The program that uses this unit
  adds its own FireDAC wait unit (ConsoleUI or VCLUI). Database failures surface as the
  FireDAC exceptions (EFDDBEngineException); callers report them as a storage error. }

interface

uses
  FireDAC.Comp.Client,
  CreditRules;

type
  TStoredLine = record
    ProductId: string;
    Quantity: Integer;
  end;

  TStoredOrder = record
    OrderId: Int64;
    CustomerId: string;
    OrderTotalCents: Int64;
    Cancelled: Boolean;
    Lines: TArray<TStoredLine>;
  end;

  /// One row of a customer's order list; OrderDate is '' for an order from an older file.
  TListedOrder = record
    OrderId: Int64;
    OrderDate: string;
    Cancelled: Boolean;
    OrderTotalCents: Int64;
    Lines: TArray<TStoredLine>;
  end;

  TCancelResult = (crCancelled, crNotFound, crAlreadyCancelled);

  TOrderStore = class
  private
    FConn: TFDConnection;
    function StartOwnWrite: Boolean;
    function HasOrderDateColumn: Boolean;
    procedure InsertLines(OrderId: Int64; const Lines: TArray<TStoredLine>);
  public
    /// Opens the database file, creating it and the schema when missing (an older file
    /// gains the cancelled_orders table and the orders.order_date column).
    constructor Create(const DbPath: string);
    destructor Destroy; override;
    /// Starts a write transaction with BEGIN IMMEDIATE: the write lock is taken now, waiting up
    /// to the busy timeout while another writer holds it. Reads made before CommitWrite or
    /// RollbackWrite see the file as it stands under that lock, and SaveOrder, ReplaceOrder and
    /// CancelOrder join the transaction instead of starting their own.
    procedure StartWrite;
    procedure CommitWrite;
    procedure RollbackWrite;
    /// Stores a new order under the next number (max + 1 over every order, cancelled or not,
    /// computed in the write transaction) and returns that number. OrderDate is the check's
    /// as-of date as YYYY-MM-DD; amending or cancelling never changes it.
    function SaveOrder(const CustomerId: string; OrderTotalCents: Int64;
      const Lines: TArray<TStoredLine>; const OrderDate: string): Int64;
    function TryLoadOrder(OrderId: Int64; out Order: TStoredOrder): Boolean;
    /// Replaces the lines and the total of a stored order in one transaction.
    procedure ReplaceOrder(OrderId, OrderTotalCents: Int64; const Lines: TArray<TStoredLine>);
    /// The open (not cancelled) orders a check of CustomerId counts, leaving out
    /// ExcludeOrderId (0 excludes nothing): the customer's order totals, and every customer's
    /// quantities per product, in product id order.
    function OpenOrders(const CustomerId: string; ExcludeOrderId: Int64): TOpenOrders;
    /// In one transaction: crNotFound when the order is not stored, crAlreadyCancelled when it
    /// is cancelled, otherwise records it as cancelled. Order is the stored order as it now
    /// stands (empty for crNotFound).
    function CancelOrder(OrderId: Int64; out Order: TStoredOrder): TCancelResult;
    /// Every order of CustomerId, cancelled ones included, in one SELECT (no transaction of
    /// its own): orders with a date first, newest date first, then the higher number; undated
    /// orders (from an older file) last, higher number first. Lines are in line order.
    function ListOrders(const CustomerId: string): TArray<TListedOrder>;
    /// Deletes every cancellation, order and line.
    procedure Reset;
  end;

/// 1 to 9 ASCII digits with a value above 0 ('001' is order 1).
function TryParseOrderId(const Text: string; out OrderId: Int64): Boolean;

implementation

uses
  System.SysUtils,
  Data.DB,
  FireDAC.Stan.Intf,
  FireDAC.Stan.Option,
  FireDAC.Stan.Def,
  FireDAC.Stan.Async,
  FireDAC.Stan.Param,
  FireDAC.Phys.Intf,
  FireDAC.Phys,
  FireDAC.Phys.SQLite,
  FireDAC.Phys.SQLiteDef,
  FireDAC.DApt;

const
  CreateOrdersSql =
    'CREATE TABLE IF NOT EXISTS orders (order_id INTEGER PRIMARY KEY, ' +
    'customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL)';
  CreateLinesSql =
    'CREATE TABLE IF NOT EXISTS order_lines (order_id INTEGER NOT NULL REFERENCES ' +
    'orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, ' +
    'quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no))';
  CreateCancelledSql =
    'CREATE TABLE IF NOT EXISTS cancelled_orders (order_id INTEGER PRIMARY KEY REFERENCES ' +
    'orders(order_id))';

function TryParseOrderId(const Text: string; out OrderId: Int64): Boolean;
var
  I: Integer;
  C: Char;
begin
  Result := False;
  OrderId := 0;
  if (Length(Text) < 1) or (Length(Text) > 9) then
    Exit;
  for I := 1 to Length(Text) do
  begin
    C := Text[I];
    if (C < '0') or (C > '9') then
    begin
      OrderId := 0;
      Exit;
    end;
    OrderId := OrderId * 10 + (Ord(C) - Ord('0'));
  end;
  Result := OrderId > 0;
  if not Result then
    OrderId := 0;
end;

{ TOrderStore }

constructor TOrderStore.Create(const DbPath: string);
begin
  inherited Create;
  FConn := TFDConnection.Create(nil);
  try
    FConn.DriverName := 'SQLite';
    FConn.Params.Values['Database'] := DbPath;
    { FireDAC's defaults are LockingMode=Exclusive (locks held until the connection
      closes, so a second form or the command line cannot use the file) and
      Synchronous=Off (a crash can lose committed orders). }
    FConn.Params.Values['LockingMode'] := 'Normal';
    FConn.Params.Values['Synchronous'] := 'Full';
    { A private cache locks the file per connection, as another process does; the static
      SQLite otherwise shares one cache (and one file lock) across the process. }
    FConn.Params.Values['SharedCache'] := 'False';
    { FireDAC applies BusyTimeout (10 s) only with LockWait; without it a busy file fails
      at once. }
    FConn.UpdateOptions.LockWait := True;
    { FireDAC.Phys.SQLite starts an xiSnapshot transaction with BEGIN IMMEDIATE, so a
      write transaction takes the write lock when it begins, as in C# and Rust. }
    FConn.TxOptions.Isolation := xiSnapshot;
    FConn.LoginPrompt := False;
    FConn.Open;
    FConn.ExecSQL(CreateOrdersSql);
    FConn.ExecSQL(CreateLinesSql);
    FConn.ExecSQL(CreateCancelledSql);
    { An older file has no order_date. The check is repeated inside the write transaction
      (which holds the write lock), so two programs opening one older file add it once. }
    if not HasOrderDateColumn then
    begin
      FConn.StartTransaction;
      try
        if not HasOrderDateColumn then
          FConn.ExecSQL('ALTER TABLE orders ADD COLUMN order_date TEXT');
        FConn.Commit;
      except
        FConn.Rollback;
        raise;
      end;
    end;
  except
    { The destructor runs after a constructor raises and frees FConn again. }
    FreeAndNil(FConn);
    raise;
  end;
end;

destructor TOrderStore.Destroy;
begin
  FConn.Free;
  inherited;
end;

function TOrderStore.HasOrderDateColumn: Boolean;
var
  Q: TFDQuery;
begin
  Result := False;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := FConn;
    Q.SQL.Text := 'PRAGMA table_info(orders)';
    Q.Open;
    while not Q.Eof do
    begin
      if SameText(Q.FieldByName('name').AsString, 'order_date') then
        Exit(True);
      Q.Next;
    end;
  finally
    Q.Free;
  end;
end;

procedure TOrderStore.StartWrite;
begin
  FConn.StartTransaction;
end;

procedure TOrderStore.CommitWrite;
begin
  FConn.Commit;
end;

procedure TOrderStore.RollbackWrite;
begin
  FConn.Rollback;
end;

/// Starts a write transaction unless StartWrite already has one open; True when this call
/// started it (and so must end it).
function TOrderStore.StartOwnWrite: Boolean;
begin
  Result := not FConn.InTransaction;
  if Result then
    FConn.StartTransaction;
end;

procedure TOrderStore.InsertLines(OrderId: Int64; const Lines: TArray<TStoredLine>);
var
  I: Integer;
begin
  for I := 0 to High(Lines) do
    FConn.ExecSQL(
      'INSERT INTO order_lines (order_id, line_no, product_id, quantity) VALUES (:o, :n, :p, :q)',
      [OrderId, I + 1, Lines[I].ProductId, Lines[I].Quantity]);
end;

function TOrderStore.SaveOrder(const CustomerId: string; OrderTotalCents: Int64;
  const Lines: TArray<TStoredLine>; const OrderDate: string): Int64;
var
  Own: Boolean;
begin
  Own := StartOwnWrite;
  try
    Result := Int64(FConn.ExecSQLScalar('SELECT COALESCE(MAX(order_id), 0) + 1 FROM orders'));
    FConn.ExecSQL(
      'INSERT INTO orders (order_id, customer_id, order_total_cents, order_date) ' +
      'VALUES (:o, :c, :t, :d)',
      [Result, CustomerId, OrderTotalCents, OrderDate]);
    InsertLines(Result, Lines);
    if Own then
      FConn.Commit;
  except
    if Own then
      FConn.Rollback;
    raise;
  end;
end;

function TOrderStore.TryLoadOrder(OrderId: Int64; out Order: TStoredOrder): Boolean;
var
  Q: TFDQuery;
  N: Integer;
begin
  Order.OrderId := 0;
  Order.CustomerId := '';
  Order.OrderTotalCents := 0;
  Order.Cancelled := False;
  SetLength(Order.Lines, 0);
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := FConn;
    Q.SQL.Text := 'SELECT customer_id, order_total_cents FROM orders WHERE order_id = :o';
    Q.ParamByName('o').DataType := ftLargeint;
    Q.ParamByName('o').AsLargeInt := OrderId;
    Q.Open;
    Result := not Q.Eof;
    if not Result then
      Exit;
    Order.OrderId := OrderId;
    Order.CustomerId := Q.FieldByName('customer_id').AsString;
    Order.OrderTotalCents := Q.FieldByName('order_total_cents').AsLargeInt;
    Q.Close;
    Order.Cancelled := Integer(FConn.ExecSQLScalar(
      'SELECT COUNT(*) FROM cancelled_orders WHERE order_id = :o', [OrderId])) > 0;
    Q.SQL.Text := 'SELECT product_id, quantity FROM order_lines WHERE order_id = :o ' +
      'ORDER BY line_no';
    Q.ParamByName('o').DataType := ftLargeint;
    Q.ParamByName('o').AsLargeInt := OrderId;
    Q.Open;
    N := 0;
    while not Q.Eof do
    begin
      SetLength(Order.Lines, N + 1);
      Order.Lines[N].ProductId := Q.FieldByName('product_id').AsString;
      Order.Lines[N].Quantity := Q.FieldByName('quantity').AsInteger;
      Inc(N);
      Q.Next;
    end;
  finally
    Q.Free;
  end;
end;

procedure TOrderStore.ReplaceOrder(OrderId, OrderTotalCents: Int64;
  const Lines: TArray<TStoredLine>);
var
  Own: Boolean;
begin
  Own := StartOwnWrite;
  try
    FConn.ExecSQL('DELETE FROM order_lines WHERE order_id = :o', [OrderId]);
    InsertLines(OrderId, Lines);
    FConn.ExecSQL('UPDATE orders SET order_total_cents = :t WHERE order_id = :o',
      [OrderTotalCents, OrderId]);
    if Own then
      FConn.Commit;
  except
    if Own then
      FConn.Rollback;
    raise;
  end;
end;

function TOrderStore.OpenOrders(const CustomerId: string; ExcludeOrderId: Int64): TOpenOrders;
var
  Q: TFDQuery;
  N: Integer;
begin
  { One statement, so the credit and the quantities come from one snapshot of the file even
    when no transaction is open (a plain check), as C# and Rust read them. The first row (kind
    0) is the customer's open credit; the rest (kind 1) are every customer's open quantities. }
  Result := NoOpenOrders;
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := FConn;
    Q.SQL.Text :=
      'SELECT 0 AS kind, '''' AS product_id, COALESCE(SUM(order_total_cents), 0) AS amount ' +
      'FROM orders WHERE customer_id = :c AND order_id <> :x ' +
      'AND order_id NOT IN (SELECT order_id FROM cancelled_orders) ' +
      'UNION ALL ' +
      'SELECT 1, product_id, SUM(quantity) FROM order_lines ' +
      'WHERE order_id <> :x AND order_id NOT IN (SELECT order_id FROM cancelled_orders) ' +
      'GROUP BY product_id ' +
      'ORDER BY kind, product_id';
    Q.ParamByName('c').DataType := ftWideString;
    Q.ParamByName('c').AsWideString := CustomerId;
    Q.ParamByName('x').DataType := ftLargeint;
    Q.ParamByName('x').AsLargeInt := ExcludeOrderId;
    Q.Open;
    Result.CreditCents := Q.FieldByName('amount').AsLargeInt;
    Q.Next;
    N := 0;
    while not Q.Eof do
    begin
      SetLength(Result.Quantities, N + 1);
      Result.Quantities[N].ProductId := Q.FieldByName('product_id').AsString;
      Result.Quantities[N].Quantity := Q.FieldByName('amount').AsInteger;
      Inc(N);
      Q.Next;
    end;
  finally
    Q.Free;
  end;
end;

function TOrderStore.ListOrders(const CustomerId: string): TArray<TListedOrder>;
var
  Q: TFDQuery;
  N, M: Integer;
  OrderId: Int64;
begin
  SetLength(Result, 0);
  Q := TFDQuery.Create(nil);
  try
    Q.Connection := FConn;
    Q.SQL.Text :=
      'SELECT o.order_id, o.order_date, o.order_total_cents, ' +
      'CASE WHEN c.order_id IS NULL THEN 0 ELSE 1 END AS cancelled, ' +
      'l.product_id, l.quantity ' +
      'FROM orders o ' +
      'LEFT JOIN order_lines l ON l.order_id = o.order_id ' +
      'LEFT JOIN cancelled_orders c ON c.order_id = o.order_id ' +
      'WHERE o.customer_id = :c ' +
      'ORDER BY o.order_date IS NULL, o.order_date DESC, o.order_id DESC, l.line_no';
    Q.ParamByName('c').DataType := ftWideString;
    Q.ParamByName('c').AsWideString := CustomerId;
    Q.Open;
    N := 0;
    while not Q.Eof do
    begin
      OrderId := Q.FieldByName('order_id').AsLargeInt;
      if (N = 0) or (Result[N - 1].OrderId <> OrderId) then
      begin
        SetLength(Result, N + 1);
        Result[N].OrderId := OrderId;
        Result[N].OrderDate := Q.FieldByName('order_date').AsString;
        Result[N].Cancelled := Q.FieldByName('cancelled').AsInteger <> 0;
        Result[N].OrderTotalCents := Q.FieldByName('order_total_cents').AsLargeInt;
        SetLength(Result[N].Lines, 0);
        Inc(N);
      end;
      if not Q.FieldByName('product_id').IsNull then
      begin
        M := Length(Result[N - 1].Lines);
        SetLength(Result[N - 1].Lines, M + 1);
        Result[N - 1].Lines[M].ProductId := Q.FieldByName('product_id').AsString;
        Result[N - 1].Lines[M].Quantity := Q.FieldByName('quantity').AsInteger;
      end;
      Q.Next;
    end;
  finally
    Q.Free;
  end;
end;

function TOrderStore.CancelOrder(OrderId: Int64; out Order: TStoredOrder): TCancelResult;
var
  Own: Boolean;
begin
  Own := StartOwnWrite;
  try
    if not TryLoadOrder(OrderId, Order) then
      Result := crNotFound
    else if Order.Cancelled then
      Result := crAlreadyCancelled
    else
    begin
      FConn.ExecSQL('INSERT INTO cancelled_orders (order_id) VALUES (:o)', [OrderId]);
      Order.Cancelled := True;
      Result := crCancelled;
    end;
    if Own then
      FConn.Commit;
  except
    if Own then
      FConn.Rollback;
    raise;
  end;
end;

procedure TOrderStore.Reset;
begin
  FConn.StartTransaction;
  try
    FConn.ExecSQL('DELETE FROM cancelled_orders');
    FConn.ExecSQL('DELETE FROM order_lines');
    FConn.ExecSQL('DELETE FROM orders');
    FConn.Commit;
  except
    FConn.Rollback;
    raise;
  end;
end;

end.
