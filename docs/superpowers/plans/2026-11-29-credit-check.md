# Release 1: Customer Credit Check Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the credit check once in Delphi (VCL app + console entry point), then independently in C# (ASP.NET Core API) and Rust (Axum API) behind one browser page. One PowerShell script proves all three match the frozen cases.

**Architecture:**
- Every implementation reads the same read-only `data/customers.json` and is checked against the same `spec/credit-check-cases.json`.
- The rules are pure code in each language (Delphi unit, C# class library, Rust lib) with a thin shell on top: a VCL form and console exe, or an HTTP API.
- `scripts/check.ps1` drives the Delphi console exe and both APIs, and reports mismatches as exact case and field.

**Tech Stack:**
- Delphi: RAD Studio 10.2 `dcc32` (Win32), `System.JSON`, DUnitX (bundled).
- C#: .NET 10, ASP.NET Core minimal API, xUnit, `Microsoft.AspNetCore.Mvc.Testing`.
- Rust: stable, Axum 0.8, Tokio, Serde, tower-http.
- Plain HTML/JS for the browser page, PowerShell 7 for the scripts, GitHub Actions for CI.

**Spec:** `docs/superpowers/specs/2026-11-29-credit-check-design.md`. The data table, case tables, reason-text templates and API contract there are authoritative. Copy their values exactly.

## Global Constraints

- All money is `Int64`/`long`/`i64` cents. No floating point anywhere, including parsing.
- Order total must match `^[0-9]{1,9}(\.[0-9]{1,2})?$` using **ASCII digits only**, and must be greater than zero. Otherwise `INVALID_ORDER_TOTAL`. The total is validated before the customer is looked up.
- Reason text is exact:
  - Approve: `Approved: order is within available credit of {available}.`
  - Hold: `Held: order exceeds available credit of {available} by {shortfall}.`
  - On a hold only, when pending > 0, append ` {pending} in pending payments not yet counted.`
- Money text is formatted as `$` + comma thousands + `.` + 2 decimals. A negative amount reads `-$200.00`. It must not depend on the machine locale.
- Reason codes are `WITHIN_AVAILABLE_CREDIT` and `EXCEEDS_AVAILABLE_CREDIT`. Error codes are `INVALID_ORDER_TOTAL` (400), `CUSTOMER_NOT_FOUND` (404) and `INVALID_REQUEST` (400, API only).
- Ports: C# is 5101, Rust is 5102, the failure demo is 5199. CORS allows `http://localhost:5101` and `http://localhost:5102`.
- Delphi:
  - Code stays within 10.2 language features: no inline `var`, fully qualified unit names (`System.SysUtils`), no third-party components.
  - Builds run only through `scripts/build-delphi.ps1` (`dcc32 --no-config`).
  - `.dpr` files reference no `.res` file.
- Commits are made as `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>`. This is already set repo-locally; verify with `git log --format='%an <%ae>'` before pushing. Synthetic data only. Nothing from any employer.
- Work on branch `release-1-credit-check`, created from `main`.

### Shared parser and formatter tables (used by every language's unit tests)

Valid order totals, as input → cents: `2500`→250000, `2500.5`→250050, `2500.01`→250001, `0.01`→1, `007.50`→750, `999999999.99`→99999999999.

Invalid order totals: `""`, `"0"`, `"0.00"`, `"-5.00"`, `"+5"`, `"10.001"`, `"1,000.00"`, `" 10.00"`, `"10.00 "`, `"$10"`, `"1."`, `".5"`, `"1e3"`, `"１０.00"` (full-width digits), `"1000000000.00"`, `"abc"`.

Money formatting, as cents → text: 0→`$0.00`, 1→`$0.01`, 50→`$0.50`, 250000→`$2,500.00`, 100000000→`$1,000,000.00`, 99999999999→`$999,999,999.99`, -20000→`-$200.00`, -1→`-$0.01`.

## Review Focus

1. **Unicode digits** such as `１０.00` must be rejected. .NET `char.IsDigit` and regex `\d` accept them, and so does Rust `is_numeric`. They are pinned by the invalid table in Tasks 2, 5 and 7.
2. **Leading zeros, a bare `1.` or `.5`, and surrounding spaces** must behave identically in all three languages. They are pinned by the shared tables in Tasks 2, 5 and 7.
3. **API bodies that are malformed**, such as non-JSON, a missing field, or `orderTotal` sent as a number, must return our `INVALID_REQUEST` shape, not the framework's default 400/415/422 response. Pinned in Tasks 6 and 8.
4. **A missing or malformed data file** (bad JSON, unknown status) must give one clear start-up error and a non-zero exit, not a crash on the first request. Pinned in Tasks 3, 5 and 7.
5. **The browser page with its backend down** must show "C# backend not reachable at http://localhost:5101" (or Rust/5102), not a blank page. Pinned by the manual check in Task 9.

---

### Task 1: Shared data, frozen cases and the checker

**Files:**
- Create: `.gitignore`, `data/customers.json`, `spec/credit-check-cases.json`, `scripts/check.ps1`
- Test: `scripts/tests/fake-cli.ps1`, `scripts/tests/test-check.ps1`

**Interfaces:**
- Produces:
  - **Cases file shape.** `{"cases":[{"id":"CC-01","title":"within limit","request":{"customerId":"C001","orderTotal":"1000.00"},"expect":{"status":200,"body":{…all 11 response fields…}}}, {"id":"CC-14",…,"expect":{"status":400,"errorCode":"INVALID_ORDER_TOTAL"}}]}`
  - **Checker parameters.** `check.ps1 -Target delphi|csharp|rust|all [-CliPath delphi/bin/CreditCheckCli.exe] [-CSharpUrl http://localhost:5101] [-RustUrl http://localhost:5102] [-DataPath data/customers.json] [-WaitSeconds 0] [-ResultJson <path>]`. The exit code is 0 only if every selected target passes every case.
  - **Checker output.** One line per differing field, in the form `FAIL <target> <caseId> <field>: expected <json>, actual <json>`. `PASS <target> <caseId>` when the case matches. Then `<target>: <n>/21 passed`.
  - **Result file.** `-ResultJson` writes `{"failures":[{"target":"csharp","case":"CC-04","field":"decision"}…]}`.
  - **How the Delphi CLI is called.** `<CliPath> --data <DataPath> <customerId> <orderTotal>`. A `.ps1` CliPath is run through `pwsh -File`.

- [ ] **Step 1: Create the branch and `.gitignore`**

Run `git switch -c release-1-credit-check`. Ignore `delphi/bin/`, `delphi/dcu/`, `*.dproj.local`, `*.identcache`, `csharp/**/bin/`, `csharp/**/obj/`, `rust/target/`, `*.user`, `.vs/` and `.env`.

- [ ] **Step 2: Write `data/customers.json`**

Use the six customers C001–C006 exactly as in the spec's data table: ids, names (C003 is `Copper Kettle Café`, saved as UTF-8 without a BOM), limits, invoice and payment ids, amounts and statuses. Keep them in the file order C001…C006.

- [ ] **Step 3: Write `spec/credit-check-cases.json`**

Add CC-01…CC-21 in order, from the spec's two case tables.
- Each 200 case's `body` holds all 11 fields:
  - The `customerName`, `creditLimitCents`, `balanceOwedCents` and `pendingPaymentsCents` values come from the data table.
  - `decision` is `"approve"` or `"hold"`.
  - The `reasonCode` matches the decision.
  - `shortfallCents` is 0 when approved.
- CC-18's `orderTotal` is `""`.

- [ ] **Step 4: Write the fake CLI and the checker's self-test**

`fake-cli.ps1` takes the same arguments as the real CLI. It finds the case whose `customerId` and `orderTotal` both match, writes its expected body (or `{"error":{"code":…,"message":"fake"}}`) to stdout, and exits with 0, 2 or 3 to match status 200, 400 or 404. If the env var `FAKE_MUTATE=CC-04` is set, it changes that case's `decision` to `"approve"`.

`test-check.ps1` asserts four things and throws on the first one that fails:
1. With the fake CLI and no mutation, the exit code is 0 and the output contains `delphi: 21/21 passed`.
2. With `FAKE_MUTATE=CC-04`, the exit code is 1.
3. In that run, the output contains exactly `FAIL delphi CC-04 decision: expected "hold", actual "approve"`.
4. In that run, `-ResultJson` holds exactly one failure: `{target: delphi, case: CC-04, field: decision}`.

- [ ] **Step 5: Run the self-test to see it fail**

Run: `pwsh scripts/tests/test-check.ps1`
Expected: it throws, because `scripts/check.ps1` doesn't exist yet.

- [ ] **Step 6: Implement `scripts/check.ps1`**

- Start the CLI with `System.Diagnostics.Process`, using `ArgumentList` (so the empty CC-18 argument survives) and `StandardOutputEncoding = UTF8`.
- Call the APIs with `Invoke-WebRequest -SkipHttpErrorCheck`.
- Compare parsed JSON field by field. For error cases, compare only the status and `error.code`.
- An API that can't be reached after `-WaitSeconds` of polling `GET /api/customers` counts as one target failure (`FAIL <target> unreachable at <url>`). It is not reported as 21 case failures.

- [ ] **Step 7: Run the self-test to see it pass**

Run: `pwsh scripts/tests/test-check.ps1`
Expected: `check.ps1 self-test passed`, exit code 0.

- [ ] **Step 8: Commit**

```bash
git add .gitignore data spec scripts
git commit -m "Add synthetic data, frozen credit check cases and checker"
```

---

### Task 2: Delphi credit rules unit, DUnitX tests and build script

**Files:**
- Create: `delphi/src/CreditRules.pas`, `scripts/build-delphi.ps1`
- Test: `delphi/tests/CreditRulesTests.dpr`, `delphi/tests/CreditRulesTestCases.pas`

**Interfaces:**
- Produces (in `CreditRules`):

```pascal
type
  TInvoiceStatus = (isOpen, isCancelled);
  TPaymentStatus = (psCleared, psPending);
  TInvoice = record Id: string; AmountCents: Int64; Status: TInvoiceStatus; end;
  TPayment = record Id: string; AmountCents: Int64; Status: TPaymentStatus; end;
  TCustomer = record
    Id, Name: string; CreditLimitCents: Int64;
    Invoices: TArray<TInvoice>; Payments: TArray<TPayment>;
  end;
  TDecision = (dcApprove, dcHold);
  TCreditCheckResult = record
    CustomerId, CustomerName: string;
    CreditLimitCents, BalanceOwedCents, PendingPaymentsCents,
    AvailableCreditCents, OrderTotalCents, ShortfallCents: Int64;
    Decision: TDecision; ReasonCode, ReasonText: string;
  end;

function TryParseOrderTotal(const Text: string; out Cents: Int64): Boolean;
function FormatMoney(Cents: Int64): string;
function BalanceOwedCents(const Customer: TCustomer): Int64;
function PendingPaymentsCents(const Customer: TCustomer): Int64;
function CheckCredit(const Customer: TCustomer; OrderTotalCents: Int64): TCreditCheckResult;
function DecisionToString(D: TDecision): string;   // 'approve' | 'hold'
```

- Produces: `scripts/build-delphi.ps1 [-Project app|cli|tests|all]` (default `all`), which writes exes to `delphi/bin/` and exits non-zero if `dcc32` fails. `delphi/bin/CreditRulesTests.exe` exits 0 only if every test passes.

- [ ] **Step 1: Write the build script**

The script runs `C:\Program Files (x86)\Embarcadero\Studio\19.0\bin\dcc32.exe` with these flags:
- `--no-config -B -Q`
- `-NSSystem;Winapi;Vcl;Vcl.Imaging;System.Win;Data`
- `-U<lib>;delphi\src` (plus `;<studio>\source\DUnitX` for the tests), `-I<lib>`, `-R<lib>`
- `-E delphi\bin`, `-NU delphi\dcu`

Here `<lib>` is `…\19.0\lib\win32\release`. It creates `delphi/bin` and `delphi/dcu` if they are missing.

- [ ] **Step 2: Write the failing DUnitX tests**

`CreditRulesTestCases.pas` contains five fixtures:
- **`TParseTests`.** One test per row of the shared valid table (asserting `TryParseOrderTotal` is True and returns the stated cents) and per row of the invalid table (asserting False). Use `[TestCase(..., '|')]` with `|` as the separator, because some inputs contain commas. Write `１０.00` as `#$FF11#$FF10'.00'` in code.
- **`TFormatTests`.** Every row of the money table.
- **`TBalanceTests`.** Build C001 from the spec in code. Assert `BalanceOwedCents = 250000` and `PendingPaymentsCents = 70000`.
- **`TCheckTests`.** For C001, assert:
  - `CheckCredit(C001, 250000)`: `dcApprove`, shortfall 0, text `Approved: order is within available credit of $2,500.00.`
  - `CheckCredit(C001, 250001)`: `dcHold`, shortfall 1, text `Held: order exceeds available credit of $2,500.00 by $0.01. $700.00 in pending payments not yet counted.`
- **C006 check.** Limit 100000, open invoices 70000 and 50000. Assert `CheckCredit(C006, 1)`: available -20000, shortfall 20001, text `Held: order exceeds available credit of -$200.00 by $200.01.`

`CreditRulesTests.dpr` is `{$APPTYPE CONSOLE}`. It runs DUnitX with the console logger and sets `ExitCode := 1` unless all tests pass.

- [ ] **Step 3: Build the tests to see them fail**

Run: `pwsh scripts/build-delphi.ps1 -Project tests`
Expected: `dcc32` fails with `F1026 File not found: 'CreditRules.pas'`.

- [ ] **Step 4: Implement `delphi/src/CreditRules.pas`**

`TryParseOrderTotal` is a hand-written scan:
- Only ASCII `'0'..'9'` and a single `.` are allowed.
- 1–9 digits before the point, and 1–2 after it when a point is present.
- The value is built in `Int64` and must be greater than 0.

`FormatMoney` builds the text by hand, with no `FormatFloat`, so the locale can't change it.

- [ ] **Step 5: Build and run the tests to see them pass**

Run: `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe`
Expected: DUnitX reports 0 failures and 0 errors, exit code 0.

- [ ] **Step 6: Commit**

```bash
git add delphi scripts/build-delphi.ps1
git commit -m "Add Delphi credit rules with DUnitX tests"
```

---

### Task 3: Delphi data loader, JSON output and console entry point

**Files:**
- Create: `delphi/src/CustomerData.pas`, `delphi/src/CreditCheckJson.pas`, `delphi/CreditCheckCli.dpr`
- Modify: `delphi/tests/CreditRulesTestCases.pas` (add a loader fixture)

**Interfaces:**
- Consumes: the Task 2 types and functions.
- Produces:

```pascal
// CustomerData
type ECustomerDataError = class(Exception);
function LoadCustomers(const Path: string): TArray<TCustomer>;   // raises ECustomerDataError with the path and reason
function TryFindCustomer(const Customers: TArray<TCustomer>; const Id: string; out Customer: TCustomer): Boolean;
function FindDefaultDataPath(const StartDir: string): string;    // walks up to find data\customers.json; '' if none
// CreditCheckJson
function ResultToJson(const R: TCreditCheckResult): string;       // the 11 contract fields, camelCase
function ErrorToJson(const Code, Message: string): string;        // {"error":{"code":…,"message":…}}
```

The CLI exit codes are 0 (success), 2 (`INVALID_ORDER_TOTAL`), 3 (`CUSTOMER_NOT_FOUND`) and 1 (bad arguments or unreadable data). The CLI writes UTF-8 without a BOM to stdout.

- [ ] **Step 1: Write the failing loader tests**

`TLoaderTests` checks three things:
- `LoadCustomers(ExtractFilePath(ParamStr(0)) + '..\..\data\customers.json')` gives six customers. `[2].Name = 'Copper Kettle Café'` and `[0].Invoices[2].Status = isCancelled`.
- A temp file containing `{"customers":[{"id":"X","name":"X","creditLimitCents":0,"invoices":[{"id":"I","amountCents":1,"status":"paid"}],"payments":[]}]}` raises `ECustomerDataError` whose message contains `paid`.
- A temp file containing `not json` raises `ECustomerDataError`.

- [ ] **Step 2: Build and run the tests to see them fail**

Run: `pwsh scripts/build-delphi.ps1 -Project tests`
Expected: the build fails because `CustomerData` is not found.

- [ ] **Step 3: Implement `CustomerData`, `CreditCheckJson` and `CreditCheckCli.dpr`**

- **Reading the file.** Read it with `TFile.ReadAllText(Path, TEncoding.UTF8)` and parse it with `TJSONObject.ParseJSONValue`. Any unknown status or missing field raises `ECustomerDataError`.
- **Building the JSON.** Build it with `TJSONObject` (`TJSONNumber` for the `Int64` values).
- **Writing to stdout.** Write `TEncoding.UTF8.GetBytes(json)` through a `THandleStream` on `GetStdHandle(STD_OUTPUT_HANDLE)`. `WriteLn` would go through the console code page.
- **Order of checks.** Validate the arguments, then load the data, then parse the order total, then look up the customer.
- **Known risk.** If `ParamStr` drops CC-18's empty argument, read the arguments with `CommandLineToArgvW` instead.

- [ ] **Step 4: Run the loader tests and the shared cases to see them pass**

Run: `pwsh scripts/build-delphi.ps1; delphi/bin/CreditRulesTests.exe; pwsh scripts/check.ps1 -Target delphi`
Expected: DUnitX reports 0 failures, then `delphi: 21/21 passed`, exit code 0.

- [ ] **Step 5: Commit**

```bash
git add delphi
git commit -m "Add Delphi data loader and console credit check entry point"
```

---

### Task 4: Delphi desktop form

**Files:**
- Create: `delphi/WholesaleOrderDesk.dpr`, `delphi/src/MainForm.pas`, `delphi/src/MainForm.dfm` (text DFM)

**Interfaces:**
- Consumes: `LoadCustomers`, `FindDefaultDataPath`, `TryFindCustomer`, `TryParseOrderTotal`, `CheckCredit`, `FormatMoney`, `BalanceOwedCents` and `PendingPaymentsCents` from earlier tasks.

- [ ] **Step 1: Implement the form, following the spec's screen sketch and four-step flow**

- **Controls.** The form has these components:
  - `cbCustomer: TComboBox`, a drop-down list showing `Name (Id)`.
  - `lblSummary` and `lblPending` for the summary lines.
  - `edOrderTotal: TEdit`.
  - `btnCheck: TButton`, set as the default button so Enter runs it.
  - `lblAvailable`, `lblDecision` (large bold text: green `APPROVE`, amber `HOLD`) and `lblReason` (word-wrapped) for the result.
  - `lblInputError` (red) for input errors.
- **Data file.** The form honours `--data <path>`. Otherwise it uses `FindDefaultDataPath(ExtractFilePath(ParamStr(0)))`.
- **Load failure.** If loading fails, the form shows the `ECustomerDataError` message in a dialog and closes.
- **Changing customer** clears the result and any input error.
- **An invalid total** shows `Enter an amount greater than zero, like 2500.00 (up to two decimals).` and leaves the result empty.
- **No business logic in the form** beyond calling the units.

- [ ] **Step 2: Build it**

Run: `pwsh scripts/build-delphi.ps1 -Project app`
Expected: `delphi/bin/WholesaleOrderDesk.exe` is produced, exit code 0.

- [ ] **Step 3: Manual check (Dmitry, or anyone at the machine)**

Launch `delphi/bin/WholesaleOrderDesk.exe` and check each of these:
- C001 with `2500.00` shows APPROVE and the CC-02 text.
- C001 with `2500.01` shows HOLD and the CC-03 text.
- C003 shows `Copper Kettle Café` correctly.
- `abc` shows the input error and no decision.

Take a screenshot of the CC-03 state for the README and save it as `docs/screenshots/delphi-hold.png`.

- [ ] **Step 4: Commit**

```bash
git add delphi docs/screenshots
git commit -m "Add Delphi credit check form"
```

---

### Task 5: C# core rules and data loading

**Files:**
- Create: `csharp/WholesaleOrderDesk.sln`, `csharp/src/WholesaleOrderDesk.Core/{WholesaleOrderDesk.Core.csproj, Models.cs, OrderTotal.cs, Money.cs, CreditRules.cs, CustomerStore.cs}`
- Test: `csharp/tests/WholesaleOrderDesk.Tests/{WholesaleOrderDesk.Tests.csproj, OrderTotalTests.cs, MoneyTests.cs, CreditRulesTests.cs, CustomerStoreTests.cs}`

**Interfaces:**
- Produces (`namespace WholesaleOrderDesk.Core`):

```csharp
public enum InvoiceStatus { Open, Cancelled }
public enum PaymentStatus { Cleared, Pending }
public sealed record Invoice(string Id, long AmountCents, InvoiceStatus Status);
public sealed record Payment(string Id, long AmountCents, PaymentStatus Status);
public sealed record Customer(string Id, string Name, long CreditLimitCents,
    IReadOnlyList<Invoice> Invoices, IReadOnlyList<Payment> Payments);
public sealed record CreditCheckResult(string CustomerId, string CustomerName,
    long CreditLimitCents, long BalanceOwedCents, long PendingPaymentsCents,
    long AvailableCreditCents, long OrderTotalCents, string Decision,
    string ReasonCode, string ReasonText, long ShortfallCents);
public static class OrderTotal { public static bool TryParse(string? text, out long cents); }
public static class Money { public static string Format(long cents); }
public static class CreditRules {
    public static long BalanceOwedCents(Customer c);
    public static long PendingPaymentsCents(Customer c);
    public static CreditCheckResult Check(Customer c, long orderTotalCents);
}
public sealed class CustomerDataException(string message) : Exception(message);
public static class CustomerStore {
    public static IReadOnlyList<Customer> Load(string path);   // throws CustomerDataException
    public static string? FindDefaultDataPath(string startDir);
}
```

- **Demo hook (needed by Task 6).** `BalanceOwedCents` filters payments with the exact text `p.Status == PaymentStatus.Cleared`, which appears exactly once in `CreditRules.cs`.

- [ ] **Step 1: Scaffold the projects**

Run `dotnet new sln`, `dotnet new classlib` (net10.0) and `dotnet new xunit`, then add both projects to the solution and add a project reference from the tests to the core.

- [ ] **Step 2: Write the failing tests**

- **`OrderTotalTests`.** `[Theory]` over the shared valid and invalid tables, including `"１０.00"`.
- **`MoneyTests`.** `[Theory]` over the money table.
- **`CreditRulesTests`.** The same assertions as Delphi's `TBalanceTests` and `TCheckTests`, plus the C006 case, using customers built in code.
- **`CustomerStoreTests`.**
  - The repo's data file loads six customers, and `[2].Name == "Copper Kettle Café"`.
  - A status of `"paid"` throws a `CustomerDataException` whose message contains `paid`.
  - `not json` throws `CustomerDataException`.

- [ ] **Step 3: Run the tests to see them fail**

Run: `dotnet test csharp`
Expected: compile errors for the missing types.

- [ ] **Step 4: Implement the core**

- `OrderTotal.TryParse` checks characters with `c is >= '0' and <= '9'`, not `char.IsDigit`.
- `CustomerStore` parses with `JsonDocument` and maps statuses by explicit string match (`"open"`, `"cancelled"`, `"cleared"`, `"pending"`).

- [ ] **Step 5: Run the tests to see them pass**

Run: `dotnet test csharp`
Expected: `Passed!`, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add csharp
git commit -m "Add C# credit rules core with tests"
```

---

### Task 6: C# API, parity run and the failure demonstration

**Files:**
- Create: `csharp/src/WholesaleOrderDesk.Api/{WholesaleOrderDesk.Api.csproj, Program.cs, CreditCheckEndpoints.cs}`, `scripts/demo-pending-bug.ps1`, `spec/demo-pending-bug-expected.json`
- Test: `csharp/tests/WholesaleOrderDesk.Tests/ApiTests.cs`

**Interfaces:**
- Consumes: everything from Task 5.
- Produces:
  - **Start-up options.** The API takes `--data <path>`, `--web <dir>` and `--urls <url>`. It defaults to `http://localhost:5101`, with the data and web paths found by walking up from the current directory.
  - **Bad data.** If the data can't be loaded, the API writes `Cannot load customer data from <path>: <reason>` to stderr and exits with code 1 before listening.
  - **Endpoints.** `GET /api/customers` and `POST /api/credit-checks`, exactly as in the spec contract, with static `web/` served at `/`.
  - **Demo expectations.** `spec/demo-pending-bug-expected.json` uses the `-ResultJson` failures shape and lists exactly the spec's eight cases and their fields under target `csharp`.

- [ ] **Step 1: Write the failing API tests (`WebApplicationFactory<Program>`)**

- POSTing `{"customerId":"C001","orderTotal":"2500.01"}` returns 200. The body has `decision == "hold"`, `shortfallCents == 1` and `reasonCode == "EXCEEDS_AVAILABLE_CREDIT"`.
- Unknown customer `C999` returns 404 with `error.code == "CUSTOMER_NOT_FOUND"`.
- Each of these bodies returns 400 with `error.code == "INVALID_REQUEST"`:
  - `not json`
  - `{}`
  - `{"customerId":"C001"}`
  - `{"customerId":"C001","orderTotal":2500.01}` (a number, not a string)
  - `[]`
- `GET /api/customers` returns six items. The first is `{"id":"C001","name":"Harbour Foods","creditLimitCents":500000,"balanceOwedCents":250000,"pendingPaymentsCents":70000}`.
- An `OPTIONS` preflight from `Origin: http://localhost:5102` gets back `Access-Control-Allow-Origin: http://localhost:5102`.

- [ ] **Step 2: Run the tests to see them fail**

Run: `dotnet test csharp`
Expected: a compile error because the `Program` type is missing.

- [ ] **Step 3: Implement the API**

- **Request parsing.** The POST handler takes the `HttpRequest` and parses the body itself with `JsonDocument`. Model binding would produce the framework's own 400 and 415 responses.
- **JSON output.** Serialize responses with the web defaults (camelCase).
- **Visible to tests.** Add `public partial class Program;` so the test project can reach `Program`.

- [ ] **Step 4: Run the tests and the shared cases to see them pass**

Run: `dotnet test csharp`. Then, in the background, `dotnet run --project csharp/src/WholesaleOrderDesk.Api`. Then run `pwsh scripts/check.ps1 -Target csharp -WaitSeconds 60`.
Expected: `Passed!`, then `csharp: 21/21 passed`.

- [ ] **Step 5: Write `scripts/demo-pending-bug.ps1`**

1. Copy `csharp/` into a new folder under `$env:TEMP` and replace the single `p.Status == PaymentStatus.Cleared` in `CreditRules.cs` with `(p.Status == PaymentStatus.Cleared || p.Status == PaymentStatus.Pending)`. Throw if the text doesn't occur exactly once.
2. Run the copied API with `--urls http://localhost:5199 --data <repo>/data/customers.json --web <repo>/web`.
3. Run `check.ps1 -Target csharp -CSharpUrl http://localhost:5199 -WaitSeconds 90 -ResultJson <tmp>`.
4. Print the CC-04 lines first.
5. Stop the API and delete the copy, in a `finally` block.
6. Report `Demo passed: exactly the expected 8 cases failed` and exit 0 when the result set equals `spec/demo-pending-bug-expected.json`. Otherwise print the difference and exit 1.

- [ ] **Step 6: Run the demo**

Run: `pwsh scripts/demo-pending-bug.ps1`
Expected: the output includes `FAIL csharp CC-04 decision: expected "hold", actual "approve"` and ends with `Demo passed: exactly the expected 8 cases failed`.

- [ ] **Step 7: Commit**

```bash
git add csharp scripts spec
git commit -m "Add C# credit check API and pending-payment failure demo"
```

---

### Task 7: Rust toolchain and credit rules library

**Files:**
- Create: `rust/Cargo.toml`, `rust/src/lib.rs`, `rust/src/money.rs`, `rust/src/rules.rs`, `rust/src/data.rs`
- Test: unit tests inside each module (`#[cfg(test)]`)

**Interfaces:**
- Produces (crate `wholesale_order_desk`):

```rust
// rules
pub enum InvoiceStatus { Open, Cancelled }
pub enum PaymentStatus { Cleared, Pending }
pub struct Invoice { pub id: String, pub amount_cents: i64, pub status: InvoiceStatus }
pub struct Payment { pub id: String, pub amount_cents: i64, pub status: PaymentStatus }
pub struct Customer { pub id: String, pub name: String, pub credit_limit_cents: i64,
                      pub invoices: Vec<Invoice>, pub payments: Vec<Payment> }
#[derive(Serialize)] #[serde(rename_all = "camelCase")]
pub struct CreditCheckResult { customer_id, customer_name, credit_limit_cents, balance_owed_cents,
    pending_payments_cents, available_credit_cents, order_total_cents,
    decision: &'static str, reason_code: &'static str, reason_text: String, shortfall_cents }
pub fn balance_owed_cents(c: &Customer) -> i64;
pub fn pending_payments_cents(c: &Customer) -> i64;
pub fn check_credit(c: &Customer, order_total_cents: i64) -> CreditCheckResult;
// money
pub fn parse_order_total(text: &str) -> Option<i64>;
pub fn format_money(cents: i64) -> String;
// data
pub fn load_customers(path: &Path) -> Result<Vec<Customer>, String>;   // Err holds path + reason
pub fn find_default_data_path(start: &Path) -> Option<PathBuf>;
```

- [ ] **Step 1: Install the toolchain**

This machine has no MSVC C++ build tools, so use the GNU host toolchain, which ships its own linker. Run `winget install --id Rustlang.Rustup -e`, then `rustup default stable-x86_64-pc-windows-gnu`.
Expected: `cargo --version` prints a version.

- [ ] **Step 2: Create the crate and write the failing tests**

Run `cargo new --lib rust --name wholesale_order_desk --vcs none`. Add `serde` (with `derive`) and `serde_json` as dependencies.

Write these tests:
- **`money`.** Table tests over the shared valid, invalid and format tables, including `"１０.00"`.
- **`rules`.** The same assertions as the Delphi and C# check tests (C001 at 250000 and 250001, and C006 at 1).
- **`data`.** The repo's data file loads six customers and `customers[2].name == "Copper Kettle Café"`. Status `"paid"` gives an `Err` containing `paid`. `not json` gives an `Err`.

- [ ] **Step 3: Run the tests to see them fail**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: compile errors for the missing items.

- [ ] **Step 4: Implement `money`, `rules` and `data`**

- `parse_order_total` uses `u8::is_ascii_digit` on the bytes.
- The statuses are serde enums with `#[serde(rename_all = "lowercase")]`, so an unknown status fails deserialization. Map serde errors to `format!("Cannot load customer data from {}: {}", path.display(), e)`.

- [ ] **Step 5: Run the tests to see them pass**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: `test result: ok`, 0 failed.

- [ ] **Step 6: Commit**

```bash
git add rust
git commit -m "Add Rust credit rules library with tests"
```

---

### Task 8: Rust Axum API and parity run

**Files:**
- Create: `rust/src/api.rs`, `rust/src/main.rs`
- Modify: `rust/Cargo.toml` (add `axum = "0.8"`, `tokio` with `full`, and `tower-http` with `cors` and `fs`; add `tower` with `util` as a dev-dependency)
- Test: `rust/tests/api.rs`

**Interfaces:**
- Consumes: everything from Task 7.
- Produces:
  - `pub fn router(customers: Arc<Vec<Customer>>, web_dir: PathBuf) -> axum::Router` in `api`.
  - The binary takes `--data <path>`, `--web <dir>` and `--port <n>` (default 5102). On data errors it prints the `Err` text to stderr and exits with code 1.

- [ ] **Step 1: Write the failing API tests (`tower::ServiceExt::oneshot`)**

Mirror Task 6, Step 1 exactly: the same requests, the same expected statuses, codes and fields. The CORS check uses `Origin: http://localhost:5101`.

- [ ] **Step 2: Run the tests to see them fail**

Run: `cargo test --manifest-path rust/Cargo.toml --test api`
Expected: a compile error because `api::router` is missing.

- [ ] **Step 3: Implement `api` and `main`**

- **Request parsing.** The POST handler takes `axum::body::Bytes` and parses it to `serde_json::Value` itself. The `Json` extractor's rejections would bypass `INVALID_REQUEST`.
- **CORS.** `CorsLayer` allowing the two origins, `GET`/`POST`, and the `content-type` header.
- **Static files.** `.fallback_service(ServeDir::new(web_dir))`.

- [ ] **Step 4: Run the tests and the shared cases to see them pass**

Run: `cargo test --manifest-path rust/Cargo.toml`. Then, in the background, `cargo run --manifest-path rust/Cargo.toml`. Then run `pwsh scripts/check.ps1 -Target rust -WaitSeconds 120`.
Expected: `test result: ok`, then `rust: 21/21 passed`.

- [ ] **Step 5: Commit**

```bash
git add rust
git commit -m "Add Rust Axum credit check API"
```

---

### Task 9: Shared browser page

**Files:**
- Create: `web/index.html`, `web/app.js`, `web/styles.css`

**Interfaces:**
- Consumes: `GET /api/customers` and `POST /api/credit-checks` on `http://localhost:5101` and `http://localhost:5102`.

- [ ] **Step 1: Implement the page, mirroring the Delphi form**

- **Backend switch.** A two-button **C# / Rust** switch, stored in `localStorage` under the key `wod.backend`. Wrap reads and writes in try/catch and default to C#. Switching reloads the customer list.
- **Summary.** It comes from the customer list (`Limit`, `Owed`, `Pending payments … (not counted)`), formatted with the same money rules.
- **Result.** It shows `APPROVE` or `HOLD`, the available credit and the exact `reasonText`, plus `Answered by C# (localhost:5101)` (or Rust).
- **Errors.** A 400 shows the input error text from Task 4. A network failure shows `C# backend not reachable at http://localhost:5101` (or Rust/5102).

- [ ] **Step 2: Manual check with both APIs running**

Open `http://localhost:5101/`. Run CC-03 on C#, switch to Rust and run it again: both show the same text and the "Answered by" line changes. Stop the Rust API and run a check: the "not reachable" message appears. Take a screenshot of the CC-03 state and save it as `docs/screenshots/web-hold.png`.

- [ ] **Step 3: Commit**

```bash
git add web docs/screenshots
git commit -m "Add shared browser page for both backends"
```

---

### Task 10: One-command local run, CI and README

**Files:**
- Create: `scripts/check-all.ps1`, `.github/workflows/ci.yml`, `README.md`

**Interfaces:**
- Consumes: every script and project above.

- [ ] **Step 1: Write `scripts/check-all.ps1`**

1. `build-delphi.ps1`
2. `CreditRulesTests.exe`
3. `dotnet test csharp`
4. `cargo test`
5. Start both APIs as background processes.
6. `check.ps1 -Target all -WaitSeconds 120`
7. Stop both APIs in a `finally` block.

The script exits non-zero if any step fails.

- [ ] **Step 2: Run it**

Run: `pwsh scripts/check-all.ps1`
Expected: `delphi: 21/21 passed`, `csharp: 21/21 passed`, `rust: 21/21 passed`, exit code 0. Then run `pwsh scripts/demo-pending-bug.ps1` and expect `Demo passed`.

- [ ] **Step 3: Write `.github/workflows/ci.yml`**

- Triggers on `push` and `pull_request`, with `permissions: contents: read`.
- **Job `csharp`** (`ubuntu-latest`): `actions/setup-dotnet` with `10.0.x`, then `dotnet test csharp`, then start the API in the background, then `pwsh scripts/check.ps1 -Target csharp -WaitSeconds 120`.
- **Job `rust`**: `dtolnay/rust-toolchain@stable`, then `cargo test`, then `cargo build`, then start the binary in the background, then `pwsh scripts/check.ps1 -Target rust -WaitSeconds 120`.
- No secrets and no artifact uploads.

- [ ] **Step 4: Write `README.md`**

Keep it short and factual:
- what the project shows and the release 1 scope
- the run commands from the spec's "Running it locally" block
- that Delphi is built and checked locally only, because hosted runners have no Delphi compiler
- the failure demo and what it proves
- the two screenshots
- a dated line with the measured local result from Step 2 (date, three 21/21 results, demo result)
- "Later releases" listing the overdue rule, quantity pricing, stock allocation, partial fulfilment and amendments

- [ ] **Step 5: Commit**

```bash
git add scripts/check-all.ps1 .github README.md
git commit -m "Add one-command local check, CI and README"
```

- [ ] **Step 6: Push to the private repository and confirm CI**

Run `git log --format='%an <%ae>'` (every line should show the Gmail identity), then `git push -u origin main release-1-credit-check`.
Expected: both CI jobs pass on the pushed branch (`gh run list --branch release-1-credit-check`). The repository stays private.
