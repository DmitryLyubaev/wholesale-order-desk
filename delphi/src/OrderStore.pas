unit OrderStore;

{ SQLite store for saved orders (FireDAC, static SQLite). The program that uses this unit
  adds its own FireDAC wait unit (ConsoleUI or VCLUI). Database failures surface as the
  FireDAC exceptions (EFDDBEngineException); callers report them as a storage error. }

interface

uses
  FireDAC.Comp.Client;

type
  TStoredLine = record
    ProductId: string;
    Quantity: Integer;
  end;

  TStoredOrder = record
    OrderId: Int64;
    CustomerId: string;
    OrderTotalCents: Int64;
    Lines: TArray<TStoredLine>;
  end;

  TOrderStore = class
  private
    FConn: TFDConnection;
    procedure InsertLines(OrderId: Int64; const Lines: TArray<TStoredLine>);
  public
    /// Opens the database file, creating it and the schema when missing.
    constructor Create(const DbPath: string);
    destructor Destroy; override;
    /// Stores a new order under the next number (max + 1, computed in the write
    /// transaction) and returns that number.
    function SaveOrder(const CustomerId: string; OrderTotalCents: Int64;
      const Lines: TArray<TStoredLine>): Int64;
    function TryLoadOrder(OrderId: Int64; out Order: TStoredOrder): Boolean;
    /// Replaces the lines and the total of a stored order in one transaction.
    procedure ReplaceOrder(OrderId, OrderTotalCents: Int64; const Lines: TArray<TStoredLine>);
    /// Deletes every order and line.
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
  const Lines: TArray<TStoredLine>): Int64;
begin
  FConn.StartTransaction;
  try
    Result := Int64(FConn.ExecSQLScalar('SELECT COALESCE(MAX(order_id), 0) + 1 FROM orders'));
    FConn.ExecSQL(
      'INSERT INTO orders (order_id, customer_id, order_total_cents) VALUES (:o, :c, :t)',
      [Result, CustomerId, OrderTotalCents]);
    InsertLines(Result, Lines);
    FConn.Commit;
  except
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
begin
  FConn.StartTransaction;
  try
    FConn.ExecSQL('DELETE FROM order_lines WHERE order_id = :o', [OrderId]);
    InsertLines(OrderId, Lines);
    FConn.ExecSQL('UPDATE orders SET order_total_cents = :t WHERE order_id = :o',
      [OrderTotalCents, OrderId]);
    FConn.Commit;
  except
    FConn.Rollback;
    raise;
  end;
end;

procedure TOrderStore.Reset;
begin
  FConn.StartTransaction;
  try
    FConn.ExecSQL('DELETE FROM order_lines');
    FConn.ExecSQL('DELETE FROM orders');
    FConn.Commit;
  except
    FConn.Rollback;
    raise;
  end;
end;

end.
