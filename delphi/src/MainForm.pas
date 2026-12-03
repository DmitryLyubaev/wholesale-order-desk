unit MainForm;

{ The credit check form. All rules, pricing, parsing and formatting live in CreditRules,
  PricingRules, CustomerData and ProductData; this unit only wires them to controls. }

interface

uses
  System.Classes,
  Vcl.ComCtrls,
  Vcl.Controls,
  Vcl.Forms,
  Vcl.StdCtrls,
  CreditRules,
  PricingRules;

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
    lblShipment: TLabel;
    lblDecision: TLabel;
    lblReason: TLabel;
    lblProduct: TLabel;
    cbProduct: TComboBox;
    lblBreaks: TLabel;
    lblQuantity: TLabel;
    edQuantity: TEdit;
    btnAddLine: TButton;
    lvLines: TListView;
    btnRemoveLine: TButton;
    chkShipPartial: TCheckBox;
    procedure FormCreate(Sender: TObject);
    procedure cbCustomerChange(Sender: TObject);
    procedure btnCheckClick(Sender: TObject);
    procedure dtAsOfChange(Sender: TObject);
    procedure cbProductChange(Sender: TObject);
    procedure btnAddLineClick(Sender: TObject);
    procedure btnRemoveLineClick(Sender: TObject);
    procedure chkShipPartialClick(Sender: TObject);
  private
    FCustomers: TArray<TCustomer>;
    FProducts: TArray<TProduct>;
    FTotalIsComputed: Boolean;
    procedure ClearResult;
    procedure ShowSummary;
    procedure ShowBreaks;
    procedure SetTotalReadOnly(ReadOnly: Boolean);
    procedure ShowPriced(const Lines: TArray<TPricedLine>);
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
  CustomerData,
  ProductData;

const
  InvalidTotalMessage = 'Enter an amount greater than zero, like 2500.00 (up to two decimals).';
  InvalidQuantityMessage = 'Enter a whole quantity from 1 to 9999. ' +
    'Lines for the same product must add up to 9999 or less.';
  BreakSeparator = ' ' + #$00B7 + ' ';

function PlainTotal(Cents: Int64): string;
begin
  Result := IntToStr(Cents div 100) + '.' + Format('%.2d', [Integer(Cents mod 100)]);
end;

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
  DataPath: string;
begin
  try
    DataPath := DataPathFromCommandLine;
    FCustomers := LoadCustomers(DataPath);
    FProducts := LoadProducts(ExtractFilePath(DataPath) + 'products.json');
  except
    on E: Exception do
    begin
      if not ((E is ECustomerDataError) or (E is EProductDataError)) then
        raise;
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
  for I := 0 to High(FProducts) do
    cbProduct.Items.Add(FProducts[I].Id + ' ' + FProducts[I].Name);
  if cbProduct.Items.Count > 0 then
    cbProduct.ItemIndex := 0;
  dtAsOf.Date := Date;
  ShowBreaks;
  ShowSummary;
  ClearResult;
end;

procedure TfrmMain.ClearResult;
var
  I, J: Integer;
begin
  for I := 0 to lvLines.Items.Count - 1 do
    for J := 1 to 6 do
      lvLines.Items[I].SubItems[J] := '';
  if FTotalIsComputed then
  begin
    edOrderTotal.Text := '';
    FTotalIsComputed := False;
  end;
  lblInputError.Caption := '';
  lblAvailable.Caption := '';
  lblShipment.Caption := '';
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

procedure TfrmMain.ShowBreaks;
var
  P: TProduct;
  I: Integer;
  S: string;
begin
  if cbProduct.ItemIndex < 0 then
  begin
    lblBreaks.Caption := '';
    Exit;
  end;
  P := FProducts[cbProduct.ItemIndex];
  S := '';
  for I := 0 to High(P.Breaks) do
  begin
    if I > 0 then
      S := S + BreakSeparator + IntToStr(P.Breaks[I].MinQuantity) + '+ ';
    S := S + FormatMoney(P.Breaks[I].UnitPriceCents);
  end;
  S := S + BreakSeparator + IntToStr(P.AvailableQuantity) + ' available';
  lblBreaks.Caption := S;
end;

procedure TfrmMain.SetTotalReadOnly(ReadOnly: Boolean);
begin
  edOrderTotal.ReadOnly := ReadOnly;
end;

procedure TfrmMain.cbProductChange(Sender: TObject);
begin
  ShowBreaks;
end;

procedure TfrmMain.btnAddLineClick(Sender: TObject);
var
  Item: TListItem;
  I: Integer;
begin
  if cbProduct.ItemIndex < 0 then
    Exit;
  if lvLines.Items.Count >= 100 then
  begin
    lblInputError.Caption := 'An order can have at most 100 lines.';
    Exit;
  end;
  Item := lvLines.Items.Add;
  Item.Caption := cbProduct.Items[cbProduct.ItemIndex];
  Item.Data := Pointer(cbProduct.ItemIndex);
  Item.SubItems.Add(edQuantity.Text);
  for I := 1 to 6 do
    Item.SubItems.Add('');
  SetTotalReadOnly(True);
  chkShipPartial.Enabled := True;
  edQuantity.Text := '';
  ClearResult;
end;

procedure TfrmMain.btnRemoveLineClick(Sender: TObject);
begin
  if lvLines.Selected = nil then
    Exit;
  lvLines.Selected.Delete;
  if lvLines.Items.Count = 0 then
  begin
    SetTotalReadOnly(False);
    edOrderTotal.Text := '';
    FTotalIsComputed := False;
    chkShipPartial.Checked := False;
    chkShipPartial.Enabled := False;
  end;
  ClearResult;
end;

procedure TfrmMain.ShowPriced(const Lines: TArray<TPricedLine>);
var
  I: Integer;
  L: TPricedLine;
begin
  for I := 0 to High(Lines) do
  begin
    L := Lines[I];
    with lvLines.Items[I].SubItems do
    begin
      Strings[1] := IntToStr(L.PricedQuantity);
      Strings[2] := FormatMoney(L.UnitPriceCents);
      Strings[3] := IntToStr(L.BreakMinQuantity) + '+';
      Strings[4] := FormatMoney(L.LineTotalCents);
      Strings[5] := IntToStr(L.AllocatedQuantity);
      Strings[6] := IntToStr(L.ShortQuantity);
    end;
  end;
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

procedure TfrmMain.chkShipPartialClick(Sender: TObject);
begin
  ClearResult;
end;

procedure TfrmMain.btnCheckClick(Sender: TObject);
var
  TotalCents: Int64;
  R: TCreditCheckResult;
  Inputs: TArray<TOrderLineInput>;
  Priced: TPricingResult;
  I: Integer;
begin
  ClearResult;
  if cbCustomer.ItemIndex < 0 then
    Exit;
  if lvLines.Items.Count > 0 then
  begin
    SetLength(Inputs, lvLines.Items.Count);
    for I := 0 to High(Inputs) do
    begin
      Inputs[I].ProductId := FProducts[Integer(lvLines.Items[I].Data)].Id;
      Inputs[I].QuantityText := lvLines.Items[I].SubItems[0];
    end;
    Priced := PriceOrder(FProducts, Inputs);
    case Priced.Error of
      peInvalidQuantity:
        begin
          lblInputError.Caption := InvalidQuantityMessage;
          Exit;
        end;
      peUnknownProduct:
        begin
          lblInputError.Caption := 'Unknown product on line ' + IntToStr(Priced.ErrorLine) + '.';
          Exit;
        end;
      peOrderTotalTooLarge:
        begin
          lblInputError.Caption := 'The order total is too large.';
          Exit;
        end;
    end;
    edOrderTotal.Text := PlainTotal(Priced.OrderTotalCents);
    FTotalIsComputed := True;
    R := CheckPricedOrder(FCustomers[cbCustomer.ItemIndex], FProducts, Priced,
      IsoDateFromDateTime(dtAsOf.Date), chkShipPartial.Checked);
    ShowPriced(R.Lines);
    if R.HasPartialTotals then
      lblShipment.Caption := 'Ships ' + FormatMoney(R.ShipTotalCents) + BreakSeparator +
        'Back order ' + FormatMoney(R.BackOrderTotalCents);
  end
  else
  begin
    if not TryParseOrderTotal(edOrderTotal.Text, TotalCents) then
    begin
      lblInputError.Caption := InvalidTotalMessage;
      Exit;
    end;
    R := CheckCredit(FCustomers[cbCustomer.ItemIndex], TotalCents,
      IsoDateFromDateTime(dtAsOf.Date));
  end;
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
