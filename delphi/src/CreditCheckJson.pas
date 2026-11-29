unit CreditCheckJson;

{ JSON bodies shared by the CLI (and any other Delphi front end): the API's success
  and error shapes. Money values are Int64 cents. }

interface

uses
  CreditRules;

function ResultToJson(const R: TCreditCheckResult): string;
function ErrorToJson(const Code, Message: string): string;

implementation

uses
  System.JSON;

function ResultToJson(const R: TCreditCheckResult): string;
var
  Obj: TJSONObject;
  Reasons: TJSONArray;
  Code: string;
begin
  Obj := TJSONObject.Create;
  try
    Obj.AddPair('customerId', R.CustomerId);
    Obj.AddPair('customerName', R.CustomerName);
    Obj.AddPair('creditLimitCents', TJSONNumber.Create(R.CreditLimitCents));
    Obj.AddPair('balanceOwedCents', TJSONNumber.Create(R.BalanceOwedCents));
    Obj.AddPair('pendingPaymentsCents', TJSONNumber.Create(R.PendingPaymentsCents));
    Obj.AddPair('availableCreditCents', TJSONNumber.Create(R.AvailableCreditCents));
    Obj.AddPair('orderTotalCents', TJSONNumber.Create(R.OrderTotalCents));
    Obj.AddPair('decision', DecisionToString(R.Decision));
    Obj.AddPair('reasonCode', R.ReasonCode);
    Obj.AddPair('reasonText', R.ReasonText);
    Obj.AddPair('shortfallCents', TJSONNumber.Create(R.ShortfallCents));
    Reasons := TJSONArray.Create;
    Obj.AddPair('holdReasons', Reasons);
    for Code in R.HoldReasons do
      Reasons.Add(Code);
    Obj.AddPair('overdueCents', TJSONNumber.Create(R.OverdueCents));
    if R.HasOldestOverdue then
    begin
      Obj.AddPair('oldestOverdueInvoiceId', R.OldestOverdueInvoiceId);
      Obj.AddPair('oldestOverdueDays', TJSONNumber.Create(R.OldestOverdueDays));
    end
    else
    begin
      Obj.AddPair('oldestOverdueInvoiceId', TJSONNull.Create);
      Obj.AddPair('oldestOverdueDays', TJSONNull.Create);
    end;
    Result := Obj.ToString;
  finally
    Obj.Free;
  end;
end;

function ErrorToJson(const Code, Message: string): string;
var
  Outer, Inner: TJSONObject;
begin
  Outer := TJSONObject.Create;
  try
    Inner := TJSONObject.Create;
    Outer.AddPair('error', Inner);
    Inner.AddPair('code', Code);
    Inner.AddPair('message', Message);
    Result := Outer.ToString;
  finally
    Outer.Free;
  end;
end;

end.
