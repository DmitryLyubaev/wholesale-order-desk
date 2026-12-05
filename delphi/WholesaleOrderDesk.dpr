program WholesaleOrderDesk;

{ VCL desktop credit check form. Optional: --data <path-to-customers.json>. }

uses
  Vcl.Forms,
  IsoDates in 'src\IsoDates.pas',
  OverdueRules in 'src\OverdueRules.pas',
  CreditRules in 'src\CreditRules.pas',
  CustomerData in 'src\CustomerData.pas',
  PricingRules in 'src\PricingRules.pas',
  ProductData in 'src\ProductData.pas',
  StockRules in 'src\StockRules.pas',
  OrderStore in 'src\OrderStore.pas',
  SavedOrders in 'src\SavedOrders.pas',
  OrderListText in 'src\OrderListText.pas',
  FireDAC.VCLUI.Wait,
  MainForm in 'src\MainForm.pas' {frmMain};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TfrmMain, frmMain);
  Application.Run;
end.
