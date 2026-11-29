program WholesaleOrderDesk;

{ VCL desktop credit check form. Optional: --data <path-to-customers.json>. }

uses
  Vcl.Forms,
  CreditRules in 'src\CreditRules.pas',
  CustomerData in 'src\CustomerData.pas',
  MainForm in 'src\MainForm.pas' {frmMain};

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TfrmMain, frmMain);
  Application.Run;
end.
