program CreditRulesTests;

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  DUnitX.TestFramework,
  DUnitX.Loggers.Console,
  FireDAC.ConsoleUI.Wait,
  IsoDates in '..\src\IsoDates.pas',
  OverdueRules in '..\src\OverdueRules.pas',
  CreditRules in '..\src\CreditRules.pas',
  CustomerData in '..\src\CustomerData.pas',
  PricingRules in '..\src\PricingRules.pas',
  ProductData in '..\src\ProductData.pas',
  StockRules in '..\src\StockRules.pas',
  CreditCheckJson in '..\src\CreditCheckJson.pas',
  OrderStore in '..\src\OrderStore.pas',
  SavedOrders in '..\src\SavedOrders.pas',
  CreditRulesTestCases in 'CreditRulesTestCases.pas',
  SavedOrderTests in 'SavedOrderTests.pas',
  OpenOrderTests in 'OpenOrderTests.pas',
  OrderListText in '..\src\OrderListText.pas',
  OrderListTextTests in 'OrderListTextTests.pas';

var
  Runner: ITestRunner;
  Results: IRunResults;
  Logger: ITestLogger;
begin
  ExitCode := 1;
  try
    TDUnitX.CheckCommandLine;
    Runner := TDUnitX.CreateRunner;
    Runner.UseRTTI := True;
    Logger := TDUnitXConsoleLogger.Create(True);
    Runner.AddLogger(Logger);
    Results := Runner.Execute;
    if Results.AllPassed then
      ExitCode := 0;
  except
    on E: Exception do
      Writeln(E.ClassName, ': ', E.Message);
  end;
end.
