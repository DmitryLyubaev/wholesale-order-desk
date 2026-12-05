unit MainForm;

{ The credit check form. All rules, pricing, parsing and formatting live in CreditRules,
  PricingRules, CustomerData and ProductData; this unit only wires them to controls. }

interface

uses
  System.Classes,
  System.Types,
  Vcl.ComCtrls,
  Vcl.Controls,
  Vcl.Forms,
  Vcl.StdCtrls,
  CreditRules,
  PricingRules,
  OrderStore,
  SavedOrders;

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
    lblAmendment: TLabel;
    lblAmending: TLabel;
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
    btnAmend: TButton;
    lblOrderNumber: TLabel;
    edOrderNumber: TEdit;
    btnLoadOrder: TButton;
    lblSaved: TLabel;
    btnSave: TButton;
    btnCancelOrder: TButton;
    btnDispatchOrder: TButton;
    lblSavedOrders: TLabel;
    cbSavedOrders: TComboBox;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure cbCustomerChange(Sender: TObject);
    procedure btnCheckClick(Sender: TObject);
    procedure dtAsOfChange(Sender: TObject);
    procedure cbProductChange(Sender: TObject);
    procedure btnAddLineClick(Sender: TObject);
    procedure btnRemoveLineClick(Sender: TObject);
    procedure chkShipPartialClick(Sender: TObject);
    procedure btnAmendClick(Sender: TObject);
    procedure btnSaveClick(Sender: TObject);
    procedure btnLoadOrderClick(Sender: TObject);
    procedure btnCancelOrderClick(Sender: TObject);
    procedure btnDispatchOrderClick(Sender: TObject);
    procedure cbSavedOrdersChange(Sender: TObject);
    procedure cbSavedOrdersCloseUp(Sender: TObject);
    procedure cbSavedOrdersKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure cbSavedOrdersKeyPress(Sender: TObject; var Key: Char);
    procedure cbSavedOrdersMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
  private
    FCustomers: TArray<TCustomer>;
    FProducts: TArray<TProduct>;
    FTotalIsComputed: Boolean;
    FAmending: Boolean;
    FOriginalLines: TArray<TOrderLineInput>;
    FStore: TOrderStore;
    FLoadedOrderId: Int64;
    FSavedOrders: TArray<TListedOrder>;
    procedure ClearResult;
    procedure RefreshSavedOrders;
    procedure PickSavedOrder;
    procedure UpdateAmendButton;
    procedure UpdateSaveButton;
    function TryRunSave(Preview: Boolean; out Priced: TPricingResult;
      out Outcome: TOrderOutcome): Boolean;
    procedure PreviewLoadedOrder;
    function TryPriceLines(out Priced: TPricingResult): Boolean;
    procedure ShowResult(const R: TCreditCheckResult);
    procedure CancelAmendment;
    procedure AmendLoadedOrder(OrderId: Int64; const Lines: TArray<TOrderLineInput>);
    function TryOpenOrders(const CustomerId: string; out Open: TOpenOrders): Boolean;
    procedure ShowSummary;
    procedure ShowBreaks;
    procedure SetTotalReadOnly(ReadOnly: Boolean);
    procedure ShowPriced(const Lines: TArray<TPricedLine>);
    function TryFindProducts(const Lines: TArray<TStoredLine>;
      out ProdIndexes: TArray<Integer>): Boolean;
    procedure ShowStoredLines(const Lines: TArray<TStoredLine>;
      const ProdIndexes: TArray<Integer>);
  end;

var
  frmMain: TfrmMain;

implementation

{$R *.dfm}

uses
  Winapi.Windows,
  System.SysUtils,
  System.UITypes,
  Vcl.Dialogs,
  Vcl.Graphics,
  IsoDates,
  OrderListText,
  CustomerData,
  ProductData;

type
  TControlCracker = class(TControl);

const
  InvalidTotalMessage = 'Enter an amount greater than zero, like 2500.00 (up to two decimals).';
  InvalidQuantityMessage = 'Enter a whole quantity from 1 to 9999. ' +
    'Lines for the same product must add up to 9999 or less.';
  BreakSeparator = ' ' + #$00B7 + ' ';
  StoreErrorMessage = 'The order store could not be read or written: ';
  PickSavedOrderText = 'Pick a saved order';
  NoSavedOrdersText = 'No saved orders';
  SavedOrdersUnavailableText = 'Saved orders unavailable';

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
  try
    FStore := TOrderStore.Create(ExtractFilePath(DataPath) + 'orders-delphi.db');
  except
    on E: Exception do
    begin
      FStore := nil;
      MessageDlg('The order store could not be opened: ' + E.Message, mtError, [mbOK], 0);
    end;
  end;
  { OnMouseWheel is protected in TControl and not published by TComboBox, so it is set here. }
  TControlCracker(cbSavedOrders).OnMouseWheel := cbSavedOrdersMouseWheel;
  for I := 0 to High(FCustomers) do
    cbCustomer.Items.Add(FCustomers[I].Name + ' (' + FCustomers[I].Id + ')');
  if cbCustomer.Items.Count > 0 then
    cbCustomer.ItemIndex := 0;
  for I := 0 to High(FProducts) do
    cbProduct.Items.Add(FProducts[I].Id + ' ' + FProducts[I].Name);
  if cbProduct.Items.Count > 0 then
    cbProduct.ItemIndex := 0;
  dtAsOf.Date := Date;
  RefreshSavedOrders;
  ShowBreaks;
  ShowSummary;
  ClearResult;
  UpdateAmendButton;
end;

procedure TfrmMain.FormDestroy(Sender: TObject);
begin
  FStore.Free;
end;

procedure TfrmMain.RefreshSavedOrders;
var
  I: Integer;
  Unavailable: Boolean;
begin
  SetLength(FSavedOrders, 0);
  Unavailable := FStore = nil;
  cbSavedOrders.Items.BeginUpdate;
  try
    cbSavedOrders.Items.Clear;
    if (FStore <> nil) and (cbCustomer.ItemIndex >= 0) then
    try
      FSavedOrders := FStore.ListOrders(FCustomers[cbCustomer.ItemIndex].Id);
    except
      on E: Exception do
      begin
        SetLength(FSavedOrders, 0);
        Unavailable := True;
        MessageDlg(StoreErrorMessage + E.Message, mtError, [mbOK], 0);
      end;
    end;
    if Unavailable then
      cbSavedOrders.Items.Add(SavedOrdersUnavailableText)
    else if Length(FSavedOrders) = 0 then
      cbSavedOrders.Items.Add(NoSavedOrdersText)
    else
    begin
      cbSavedOrders.Items.Add(PickSavedOrderText);
      for I := 0 to High(FSavedOrders) do
        cbSavedOrders.Items.Add(SavedOrderText(FSavedOrders[I]));
    end;
  finally
    cbSavedOrders.Items.EndUpdate;
  end;
  cbSavedOrders.ItemIndex := 0;
  cbSavedOrders.Enabled := Length(FSavedOrders) > 0;
end;

{ Loads the order the drop-down is on, then puts the drop-down back on its prompt. It acts only
  when an order is selected, so a second call (a click sends both CBN_SELCHANGE and
  CBN_CLOSEUP) loads nothing. }
procedure TfrmMain.PickSavedOrder;
var
  Index: Integer;
begin
  Index := cbSavedOrders.ItemIndex;
  if (Index < 1) or (Index > Length(FSavedOrders)) then
    Exit;
  edOrderNumber.Text := IntToStr(FSavedOrders[Index - 1].OrderId);
  btnLoadOrderClick(btnLoadOrder);
  cbSavedOrders.ItemIndex := 0;
end;

{ A pick is deliberate: a click or Enter in the open list (OnCloseUp), or a selection change
  on the closed control (the scripted driver's CB_SETCURSEL and CBN_SELCHANGE). Moving inside
  the open list loads nothing. }
procedure TfrmMain.cbSavedOrdersChange(Sender: TObject);
begin
  if cbSavedOrders.DroppedDown then
    Exit;
  PickSavedOrder;
end;

procedure TfrmMain.cbSavedOrdersCloseUp(Sender: TObject);
begin
  PickSavedOrder;
end;

{ On the closed control the arrow (including Left and Right), Home, End and Page keys open the
  list instead of changing the selection. Alt+Down and F4 already open it and are left alone. }
procedure TfrmMain.cbSavedOrdersKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if cbSavedOrders.DroppedDown or (ssAlt in Shift) then
    Exit;
  case Key of
    VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT, VK_HOME, VK_END, VK_PRIOR, VK_NEXT:
      begin
        cbSavedOrders.DroppedDown := True;
        Key := 0;
      end;
  end;
end;

{ On the closed control a typed character would jump to the item that starts with it, which is a
  selection change and so a pick. It is swallowed and does not open the list. Enter, Tab and
  Esc are below ' ' and pass. Inside the open list OnChange is ignored while DroppedDown, so
  type-ahead there only moves the highlight; the pick still happens at OnCloseUp. }
procedure TfrmMain.cbSavedOrdersKeyPress(Sender: TObject; var Key: Char);
begin
  if (not cbSavedOrders.DroppedDown) and (Key >= ' ') then
    Key := #0;
end;

procedure TfrmMain.cbSavedOrdersMouseWheel(Sender: TObject; Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
begin
  if not cbSavedOrders.DroppedDown then
    Handled := True;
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
  lblAmendment.Caption := '';
  lblDecision.Caption := '';
  lblReason.Caption := '';
  lblSaved.Caption := '';
end;

procedure TfrmMain.UpdateAmendButton;
begin
  btnAmend.Enabled := FAmending or (lvLines.Items.Count > 0);
  UpdateSaveButton;
end;

procedure TfrmMain.UpdateSaveButton;
begin
  if FLoadedOrderId > 0 then
    btnSave.Caption := 'Save amendment'
  else
    btnSave.Caption := 'Save order';
  btnSave.Enabled := (FStore <> nil) and (lvLines.Items.Count > 0) and
    ((FLoadedOrderId > 0) or not FAmending);
  btnLoadOrder.Enabled := FStore <> nil;
  btnCancelOrder.Enabled := FLoadedOrderId > 0;
  btnDispatchOrder.Enabled := btnCancelOrder.Enabled;
  { Check previews a loaded order: the amendment is judged without being saved, so a plain
    check (which would count the order itself as open) is never run for it. }
  btnCheck.Enabled := (FLoadedOrderId = 0) or btnSave.Enabled;
end;

procedure TfrmMain.CancelAmendment;
begin
  FAmending := False;
  FLoadedOrderId := 0;
  SetLength(FOriginalLines, 0);
  lblAmending.Caption := '';
  btnAmend.Caption := 'Start amendment';
  UpdateAmendButton;
end;

procedure TfrmMain.AmendLoadedOrder(OrderId: Int64; const Lines: TArray<TOrderLineInput>);
begin
  FOriginalLines := Copy(Lines);
  FAmending := True;
  FLoadedOrderId := OrderId;
  if Length(Lines) = 1 then
    lblAmending.Caption := 'Amending order ' + IntToStr(OrderId) + ' (1 line)'
  else
    lblAmending.Caption := 'Amending order ' + IntToStr(OrderId) + ' (' +
      IntToStr(Length(Lines)) + ' lines)';
  btnAmend.Caption := 'Cancel amendment';
  UpdateAmendButton;
end;

function TfrmMain.TryOpenOrders(const CustomerId: string; out Open: TOpenOrders): Boolean;
begin
  Result := False;
  try
    Open := OpenOrdersFor(FStore, CustomerId);
  except
    on E: Exception do
    begin
      MessageDlg(StoreErrorMessage + E.Message, mtError, [mbOK], 0);
      Exit;
    end;
  end;
  Result := True;
end;

procedure TfrmMain.btnAmendClick(Sender: TObject);
var
  I: Integer;
begin
  if FAmending then
    CancelAmendment
  else
  begin
    SetLength(FOriginalLines, lvLines.Items.Count);
    for I := 0 to High(FOriginalLines) do
    begin
      FOriginalLines[I].ProductId := FProducts[Integer(lvLines.Items[I].Data)].Id;
      FOriginalLines[I].QuantityText := lvLines.Items[I].SubItems[0];
    end;
    FAmending := True;
    if Length(FOriginalLines) = 1 then
      lblAmending.Caption := 'Amending an order of 1 line'
    else
      lblAmending.Caption := 'Amending an order of ' + IntToStr(Length(FOriginalLines)) + ' lines';
    btnAmend.Caption := 'Cancel amendment';
    UpdateAmendButton;
  end;
  ClearResult;
end;

{ Owed counts the customer's dispatched orders from the store, through the same unit as the
  checks. When the store cannot be read the figure is the data file's alone, as without a
  store. }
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
  try
    C := CustomerWithDispatches(FStore, C);
  except
    on E: Exception do
      MessageDlg(StoreErrorMessage + E.Message, mtError, [mbOK], 0);
  end;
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
  UpdateAmendButton;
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
  UpdateAmendButton;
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
  CancelAmendment;
  ShowSummary;
  ClearResult;
  RefreshSavedOrders;
end;

procedure TfrmMain.dtAsOfChange(Sender: TObject);
begin
  ClearResult;
end;

procedure TfrmMain.chkShipPartialClick(Sender: TObject);
begin
  ClearResult;
end;

function TfrmMain.TryPriceLines(out Priced: TPricingResult): Boolean;
var
  Inputs: TArray<TOrderLineInput>;
  I: Integer;
begin
  Result := False;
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
  Result := True;
end;

procedure TfrmMain.ShowResult(const R: TCreditCheckResult);
var
  Delta: Int64;
begin
  ShowPriced(R.Lines);
  if R.HasPartialTotals then
    lblShipment.Caption := 'Ships ' + FormatMoney(R.ShipTotalCents) + BreakSeparator +
      'Back order ' + FormatMoney(R.BackOrderTotalCents);
  if R.HasAmendment then
  begin
    Delta := R.AmendmentDeltaCents;
    if Delta > 0 then
      lblAmendment.Caption := 'Original ' + FormatMoney(R.OriginalTotalCents) + BreakSeparator +
        'Change +' + FormatMoney(Delta)
    else
      lblAmendment.Caption := 'Original ' + FormatMoney(R.OriginalTotalCents) + BreakSeparator +
        'Change ' + FormatMoney(Delta);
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

procedure TfrmMain.btnCheckClick(Sender: TObject);
var
  TotalCents: Int64;
  R: TCreditCheckResult;
  Priced, OriginalPriced: TPricingResult;
  Customer: TCustomer;
  Open: TOpenOrders;
begin
  if FLoadedOrderId > 0 then
  begin
    PreviewLoadedOrder;
    Exit;
  end;
  ClearResult;
  if cbCustomer.ItemIndex < 0 then
    Exit;
  Customer := FCustomers[cbCustomer.ItemIndex];
  if lvLines.Items.Count > 0 then
  begin
    if not TryPriceLines(Priced) then
      Exit;
    if FAmending then
    begin
      OriginalPriced := PriceOrder(FProducts, FOriginalLines);
      case OriginalPriced.Error of
        peInvalidQuantity:
          begin
            lblInputError.Caption := 'Original line ' + IntToStr(OriginalPriced.ErrorLine) +
              ': ' + InvalidQuantityMessage;
            Exit;
          end;
        peUnknownProduct:
          begin
            lblInputError.Caption := 'Unknown product on original line ' +
              IntToStr(OriginalPriced.ErrorLine) + '.';
            Exit;
          end;
        peOrderTotalTooLarge:
          begin
            lblInputError.Caption := 'The original order total is too large.';
            Exit;
          end;
      end;
    end;
    if not TryOpenOrders(Customer.Id, Open) then
      Exit;
    edOrderTotal.Text := PlainTotal(Priced.OrderTotalCents);
    FTotalIsComputed := True;
    if FAmending then
      R := CheckAmendedOrder(Customer, FProducts, Priced, OriginalPriced,
        IsoDateFromDateTime(dtAsOf.Date), chkShipPartial.Checked, Open)
    else
      R := CheckPricedOrder(Customer, FProducts, Priced, IsoDateFromDateTime(dtAsOf.Date),
        chkShipPartial.Checked, Open);
  end
  else
  begin
    if not TryParseOrderTotal(edOrderTotal.Text, TotalCents) then
    begin
      lblInputError.Caption := InvalidTotalMessage;
      Exit;
    end;
    if not TryOpenOrders(Customer.Id, Open) then
      Exit;
    R := CheckCredit(Customer, TotalCents, IsoDateFromDateTime(dtAsOf.Date), Open);
  end;
  ShowResult(R);
end;

function TfrmMain.TryRunSave(Preview: Boolean; out Priced: TPricingResult;
  out Outcome: TOrderOutcome): Boolean;
var
  Stored: TStoredOrder;
  Customer: TCustomer;
  AsOf: TIsoDate;
begin
  Result := False;
  if (FStore = nil) or (cbCustomer.ItemIndex < 0) or (lvLines.Items.Count = 0) then
    Exit;
  if not TryPriceLines(Priced) then
    Exit;
  Customer := FCustomers[cbCustomer.ItemIndex];
  AsOf := IsoDateFromDateTime(dtAsOf.Date);
  try
    if FLoadedOrderId > 0 then
    begin
      { The amendment calls re-load the order in their own transaction; only the number is used. }
      Stored := Default(TStoredOrder);
      Stored.OrderId := FLoadedOrderId;
      if Preview then
        Outcome := PreviewAmendment(FStore, Stored, Customer, FProducts, Priced, AsOf,
          chkShipPartial.Checked)
      else
        Outcome := AmendSavedOrder(FStore, Stored, Customer, FProducts, Priced, AsOf,
          chkShipPartial.Checked);
    end
    else if Preview then
      Exit { a preview never saves a new order }
    else
      Outcome := SaveCheckedOrder(FStore, Customer, FProducts, Priced, AsOf,
        chkShipPartial.Checked);
  except
    on E: EStoredOrderCancelled do
    begin
      lblSaved.Caption := 'Order ' + IntToStr(FLoadedOrderId) + ' is cancelled.';
      CancelAmendment;
      Exit;
    end;
    on E: EStoredOrderDispatched do
    begin
      lblSaved.Caption := 'Order ' + IntToStr(FLoadedOrderId) + ' is dispatched.';
      CancelAmendment;
      Exit;
    end;
    on E: EStoredOrderNotFound do
    begin
      lblSaved.Caption := 'No order ' + IntToStr(FLoadedOrderId) + '.';
      CancelAmendment;
      Exit;
    end;
    on E: Exception do
    begin
      MessageDlg(StoreErrorMessage + E.Message, mtError, [mbOK], 0);
      Exit;
    end;
  end;
  Result := True;
end;

procedure TfrmMain.PreviewLoadedOrder;
var
  Priced: TPricingResult;
  Outcome: TOrderOutcome;
begin
  ClearResult;
  if not TryRunSave(True, Priced, Outcome) then
    Exit;
  edOrderTotal.Text := PlainTotal(Priced.OrderTotalCents);
  FTotalIsComputed := True;
  ShowResult(Outcome.Result);
  { Nothing was written and the order stays loaded. }
  lblSaved.Caption := 'Preview of order ' + IntToStr(FLoadedOrderId) + ': nothing was saved.';
end;

procedure TfrmMain.btnSaveClick(Sender: TObject);
var
  Priced: TPricingResult;
  Outcome: TOrderOutcome;
  SavedLines: TArray<TOrderLineInput>;
  I: Integer;
begin
  ClearResult;
  if not TryRunSave(False, Priced, Outcome) then
    Exit;
  edOrderTotal.Text := PlainTotal(Priced.OrderTotalCents);
  FTotalIsComputed := True;
  ShowResult(Outcome.Result);
  if Outcome.Saved then
  begin
    if FLoadedOrderId > 0 then
      lblSaved.Caption := 'Order ' + IntToStr(Outcome.OrderId) + ' amended.'
    else
      lblSaved.Caption := 'Saved as order ' + IntToStr(Outcome.OrderId) + '.';
    { The saved order stays loaded, with the saved lines as the new original. }
    SetLength(SavedLines, Length(Outcome.Result.Lines));
    for I := 0 to High(SavedLines) do
    begin
      SavedLines[I].ProductId := Outcome.Result.Lines[I].ProductId;
      SavedLines[I].QuantityText := IntToStr(Outcome.Result.Lines[I].Quantity);
    end;
    AmendLoadedOrder(Outcome.OrderId, SavedLines);
    RefreshSavedOrders;
  end
  else if FLoadedOrderId > 0 then
    lblSaved.Caption := 'Not saved: the amendment is held.'
  else
    lblSaved.Caption := 'Not saved: the order is held.';
end;

function TfrmMain.TryFindProducts(const Lines: TArray<TStoredLine>;
  out ProdIndexes: TArray<Integer>): Boolean;
var
  I, J: Integer;
begin
  Result := True;
  SetLength(ProdIndexes, Length(Lines));
  for I := 0 to High(Lines) do
  begin
    ProdIndexes[I] := -1;
    for J := 0 to High(FProducts) do
      if FProducts[J].Id = Lines[I].ProductId then
        ProdIndexes[I] := J;
    if ProdIndexes[I] < 0 then
      Result := False;
  end;
end;

{ Replaces the screen's lines with stored ones; ProdIndexes come from TryFindProducts. }
procedure TfrmMain.ShowStoredLines(const Lines: TArray<TStoredLine>;
  const ProdIndexes: TArray<Integer>);
var
  I, J: Integer;
  Item: TListItem;
begin
  lvLines.Items.Clear;
  for I := 0 to High(Lines) do
  begin
    Item := lvLines.Items.Add;
    Item.Caption := cbProduct.Items[ProdIndexes[I]];
    Item.Data := Pointer(ProdIndexes[I]);
    Item.SubItems.Add(IntToStr(Lines[I].Quantity));
    for J := 1 to 6 do
      Item.SubItems.Add('');
  end;
  SetTotalReadOnly(True);
  edOrderTotal.Text := '';
  FTotalIsComputed := False;
  chkShipPartial.Enabled := True;
end;

procedure TfrmMain.btnLoadOrderClick(Sender: TObject);
var
  OrderId: Int64;
  Stored: TStoredOrder;
  Found: Boolean;
  CustIndex, I: Integer;
  Parsed: Boolean;
  ProdIndexes: TArray<Integer>;
  Original: TArray<TOrderLineInput>;
begin
  if FStore = nil then
    Exit;
  Found := False;
  Parsed := TryParseOrderId(edOrderNumber.Text, OrderId);
  if Parsed then
  try
    Found := FStore.TryLoadOrder(OrderId, Stored);
  except
    on E: Exception do
    begin
      MessageDlg(StoreErrorMessage + E.Message, mtError, [mbOK], 0);
      Exit;
    end;
  end;
  if not Found then
  begin
    ClearResult;
    if Parsed then
      lblSaved.Caption := 'No order ' + IntToStr(OrderId) + '.'
    else
      lblSaved.Caption := 'No order ' + edOrderNumber.Text + '.';
    RefreshSavedOrders;
    Exit;
  end;
  { Refuse before touching the form when the order refers to a customer or product that
    is no longer available. }
  CustIndex := -1;
  for I := 0 to High(FCustomers) do
    if FCustomers[I].Id = Stored.CustomerId then
      CustIndex := I;
  if not TryFindProducts(Stored.Lines, ProdIndexes) then
    CustIndex := -1;
  if CustIndex < 0 then
  begin
    lblSaved.Caption := 'Cannot load order ' + IntToStr(OrderId) +
      ': it refers to data that is no longer available.';
    RefreshSavedOrders;
    Exit;
  end;
  { Set the customer first: changing it through the combo box cancels an amendment. }
  cbCustomer.ItemIndex := CustIndex;
  ShowSummary;
  ShowStoredLines(Stored.Lines, ProdIndexes);
  SetLength(Original, Length(Stored.Lines));
  for I := 0 to High(Stored.Lines) do
  begin
    Original[I].ProductId := Stored.Lines[I].ProductId;
    Original[I].QuantityText := IntToStr(Stored.Lines[I].Quantity);
  end;
  { A cancelled or dispatched order fills the screen but starts no amendment: Save order then
    saves its lines as a new order. }
  if Stored.Cancelled or (Stored.DispatchDate <> '') then
    CancelAmendment
  else
    AmendLoadedOrder(Stored.OrderId, Original);
  ClearResult;
  if Stored.Cancelled then
    lblSaved.Caption := 'Order ' + IntToStr(Stored.OrderId) + ' is cancelled.'
  else if Stored.DispatchDate <> '' then
    lblSaved.Caption := 'Order ' + IntToStr(Stored.OrderId) + ' is dispatched.';
  RefreshSavedOrders;
end;

procedure TfrmMain.btnCancelOrderClick(Sender: TObject);
var
  OrderId: Int64;
  Stored: TStoredOrder;
  Outcome: TCancelResult;
begin
  if (FStore = nil) or (FLoadedOrderId <= 0) then
    Exit;
  OrderId := FLoadedOrderId;
  { Cancelling cannot be undone, so ask first; No changes nothing. }
  if MessageDlg('Cancel order ' + IntToStr(OrderId) + '? It cannot be undone.',
    mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    Exit;
  ClearResult;
  try
    Outcome := FStore.CancelOrder(OrderId, Stored);
  except
    on E: Exception do
    begin
      MessageDlg(StoreErrorMessage + E.Message, mtError, [mbOK], 0);
      Exit;
    end;
  end;
  case Outcome of
    crCancelled:
      lblSaved.Caption := 'Order ' + IntToStr(OrderId) + ' cancelled.';
    crAlreadyCancelled:
      lblSaved.Caption := 'Order ' + IntToStr(OrderId) + ' is cancelled.';
    crDispatched:
      lblSaved.Caption := 'Order ' + IntToStr(OrderId) + ' is dispatched.';
  else
    lblSaved.Caption := 'No order ' + IntToStr(OrderId) + '.';
  end;
  { The amendment ends; the customer and lines stay. }
  CancelAmendment;
  RefreshSavedOrders;
end;

{ Dispatches the stored order on the as-of date, whatever lines have been edited since it was
  loaded. }
procedure TfrmMain.btnDispatchOrderClick(Sender: TObject);
var
  OrderId: Int64;
  Stored: TStoredOrder;
  Outcome: TDispatchResult;
  Refusal: string;
  ProdIndexes: TArray<Integer>;
begin
  if (FStore = nil) or (FLoadedOrderId <= 0) then
    Exit;
  OrderId := FLoadedOrderId;
  { Dispatching cannot be undone, so ask first; No changes nothing. }
  if MessageDlg('Dispatch order ' + IntToStr(OrderId) + '? It cannot be undone.',
    mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    Exit;
  ClearResult;
  try
    Outcome := DispatchSavedOrder(FStore, OrderId, FProducts, IsoDateFromDateTime(dtAsOf.Date),
      Stored, Refusal);
  except
    on E: Exception do
    begin
      MessageDlg(StoreErrorMessage + E.Message, mtError, [mbOK], 0);
      Exit;
    end;
  end;
  case Outcome of
    drDispatched:
      begin
        { The screen shows exactly what shipped. A product that has left the catalogue has no
          stock, so a dispatched order's products are always found. }
        if TryFindProducts(Stored.Lines, ProdIndexes) then
          ShowStoredLines(Stored.Lines, ProdIndexes);
        CancelAmendment;
        lblSaved.Caption := 'Order ' + IntToStr(OrderId) + ' dispatched.';
        ShowSummary;
      end;
    drAlreadyDispatched:
      begin
        lblSaved.Caption := 'Order ' + IntToStr(OrderId) + ' is dispatched.';
        CancelAmendment;
      end;
    drCancelled:
      begin
        lblSaved.Caption := 'Order ' + IntToStr(OrderId) + ' is cancelled.';
        CancelAmendment;
      end;
    drNotFound:
      begin
        lblSaved.Caption := 'No order ' + IntToStr(OrderId) + '.';
        CancelAmendment;
      end;
  else
    { The refusal's message; the order stays loaded. }
    lblSaved.Caption := Refusal;
  end;
  RefreshSavedOrders;
end;

end.
