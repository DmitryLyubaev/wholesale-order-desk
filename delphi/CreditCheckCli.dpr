program CreditCheckCli;

{ Console entry point for the shared credit check cases.
  Usage: CreditCheckCli.exe --data <customers.json> <customerId> <orderTotal>
  Writes one UTF-8 JSON document (no BOM) to stdout.
  Exit codes: 0 ok, 2 INVALID_ORDER_TOTAL, 3 CUSTOMER_NOT_FOUND, 1 anything else. }

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  System.Classes,
  Winapi.Windows,
  Winapi.ShellAPI,
  CreditRules in 'src\CreditRules.pas',
  CustomerData in 'src\CustomerData.pas',
  CreditCheckJson in 'src\CreditCheckJson.pas';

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

function Run: Integer;
var
  Args: TArray<string>;
  DataPath, CustomerId, TotalText: string;
  Customers: TArray<TCustomer>;
  Customer: TCustomer;
  TotalCents: Int64;
begin
  Args := GetArguments;
  if (Length(Args) <> 5) or (Args[1] <> '--data') then
  begin
    WriteErr('Usage: CreditCheckCli.exe --data <customers.json> <customerId> <orderTotal>');
    Exit(1);
  end;
  DataPath := Args[2];
  CustomerId := Args[3];
  TotalText := Args[4];

  try
    Customers := LoadCustomers(DataPath);
  except
    on E: Exception do
    begin
      WriteErr(E.Message);
      Exit(1);
    end;
  end;

  if not TryParseOrderTotal(TotalText, TotalCents) then
  begin
    WriteUtf8(ErrorToJson('INVALID_ORDER_TOTAL',
      'Order total must be a positive amount with at most 9 digits and 2 decimals, for example 2500.01.'));
    Exit(2);
  end;

  if not TryFindCustomer(Customers, CustomerId, Customer) then
  begin
    WriteUtf8(ErrorToJson('CUSTOMER_NOT_FOUND', 'No customer with id "' + CustomerId + '".'));
    Exit(3);
  end;

  WriteUtf8(ResultToJson(CheckCredit(Customer, TotalCents)));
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
