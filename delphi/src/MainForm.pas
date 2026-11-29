unit MainForm;

{ The credit check form. All rules, parsing and formatting live in CreditRules and
  CustomerData; this unit only wires them to controls. }

interface

uses
  System.Classes,
  Vcl.ComCtrls,
  Vcl.Controls,
  Vcl.Forms,
  Vcl.StdCtrls,
  CreditRules;

type
  TfrmMain = class(TForm)
    lblCustomer: TLabel;
    cbCustomer: TComboBox;
    lblSummary: TLabel;
    lblPending: TLabel;
    lblOrderTotal: TLabel;
    edOrderTotal: TEdit;
    btnCheck: TButton;
    lblAsOf: TLabel;
    dtAsOf: TDateTimePicker;
    lblInputError: TLabel;
    lblAvailable: TLabel;
    lblDecision: TLabel;
    lblReason: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure cbCustomerChange(Sender: TObject);
    procedure btnCheckClick(Sender: TObject);
    procedure dtAsOfChange(Sender: TObject);
  private
    FCustomers: TArray<TCustomer>;
    procedure ClearResult;
    procedure ShowSummary;
  end;

var
  frmMain: TfrmMain;

implementation

{$R *.dfm}

uses
  System.SysUtils,
  System.UITypes,
  Vcl.Dialogs,
  Vcl.Graphics,
  IsoDates,
  CustomerData;

const
  InvalidTotalMessage = 'Enter an amount greater than zero, like 2500.00 (up to two decimals).';

function DataPathFromCommandLine: string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to ParamCount - 1 do
    if ParamStr(I) = '--data' then
      Exit(ParamStr(I + 1));
  Result := FindDefaultDataPath(ExtractFilePath(ParamStr(0)));
end;

procedure TfrmMain.FormCreate(Sender: TObject);
var
  I: Integer;
begin
  try
    FCustomers := LoadCustomers(DataPathFromCommandLine);
  except
    on E: ECustomerDataError do
    begin
      MessageDlg(E.Message, mtError, [mbOK], 0);
      Application.ShowMainForm := False;
      Application.Terminate;
      Exit;
    end;
  end;
  for I := 0 to High(FCustomers) do
    cbCustomer.Items.Add(FCustomers[I].Name + ' (' + FCustomers[I].Id + ')');
  if cbCustomer.Items.Count > 0 then
    cbCustomer.ItemIndex := 0;
  dtAsOf.Date := Date;
  ShowSummary;
  ClearResult;
end;

procedure TfrmMain.ClearResult;
begin
  lblInputError.Caption := '';
  lblAvailable.Caption := '';
  lblDecision.Caption := '';
  lblReason.Caption := '';
end;

procedure TfrmMain.ShowSummary;
var
  C: TCustomer;
begin
  if cbCustomer.ItemIndex < 0 then
  begin
    lblSummary.Caption := '';
    lblPending.Caption := '';
    Exit;
  end;
  C := FCustomers[cbCustomer.ItemIndex];
  lblSummary.Caption := 'Limit ' + FormatMoney(C.CreditLimitCents) +
    '   Owed ' + FormatMoney(BalanceOwedCents(C));
  lblPending.Caption := 'Pending payments ' + FormatMoney(PendingPaymentsCents(C)) +
    ' (not counted)';
end;

procedure TfrmMain.cbCustomerChange(Sender: TObject);
begin
  ShowSummary;
  ClearResult;
end;

procedure TfrmMain.dtAsOfChange(Sender: TObject);
begin
  ClearResult;
end;

procedure TfrmMain.btnCheckClick(Sender: TObject);
var
  TotalCents: Int64;
  R: TCreditCheckResult;
begin
  ClearResult;
  if cbCustomer.ItemIndex < 0 then
    Exit;
  if not TryParseOrderTotal(edOrderTotal.Text, TotalCents) then
  begin
    lblInputError.Caption := InvalidTotalMessage;
    Exit;
  end;
  R := CheckCredit(FCustomers[cbCustomer.ItemIndex], TotalCents, IsoDateFromDateTime(dtAsOf.Date));
  lblAvailable.Caption := 'Available credit  ' + FormatMoney(R.AvailableCreditCents);
  if R.Decision = dcApprove then
  begin
    lblDecision.Caption := 'APPROVE';
    lblDecision.Font.Color := TColor($00008000);
  end
  else
  begin
    lblDecision.Caption := 'HOLD';
    lblDecision.Font.Color := TColor($00008CE6);
  end;
  lblReason.Caption := R.ReasonText;
end;

end.
