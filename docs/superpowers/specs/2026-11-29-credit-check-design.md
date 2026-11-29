# Release 1: customer credit check (design)

Date: 29 November 2026. Status: written for Dmitry's review.

## Intent

Wholesale Order Desk is a personal portfolio project for senior full-time engineering
roles. It shows one business application growing feature by feature, first in Delphi, then
ported to C# and Rust, with a single set of synthetic cases proving that all three behave
the same. Every feature lands in the same three growing applications. Nothing is rewritten
from scratch per feature.

Release 1 is the smallest useful slice: a clerk picks a fictional customer, enters a
proposed order total, and sees the available credit, an approve or hold decision, and the
reason.

## Goals

- One set of credit rules, written down with expected results before any code.
- A Delphi Windows desktop app whose rules live in a unit separate from the form, plus a
  command-line entry point over the same rules for automated checks.
- A C# ASP.NET Core JSON API and a Rust Axum JSON API with an identical contract.
- One plain browser page that can switch between the C# and Rust backends.
- One script that runs the shared cases against Delphi, C# and Rust and reports any
  difference as the exact case, field, expected value and actual value.
- A repeatable demonstration of the checks failing when a pending payment is counted as
  cleared.

## Non-goals (later releases, each added to the existing apps)

- An overdue-invoice rule (the likely second feature).
- Quantity pricing, stock allocation, partial fulfilment, order amendments.
- Editing customers, invoices or payments; any database; authentication; deployment.
- Saving the order itself. Release 1 only checks credit.

## Anti-goals

- Any workplace code, names, schemas, data, screenshots or wording. All code is original
  and all data is synthetic.
- Floating-point money anywhere.
- Ports that drift: a rule change lands in the spec and cases first, then in all three apps.
- Git history under any identity other than `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>`.
  The repository stays private until Dmitry approves publication.

## Constraints

- Delphi: the RAD Studio 10.2 command-line compiler on this machine (`dcc32` 32.0, Win32
  only). Code stays within 10.2 language features, so no inline `var` declarations. JSON
  uses the built-in `System.JSON`. No third-party components.
- Delphi builds run `dcc32 --no-config` with only the 10.2 RTL/VCL library paths (and the
  bundled DUnitX source path for the test project) passed explicitly, so nothing from the
  IDE's library path is picked up.
- C#: .NET 10 SDK (installed), minimal API, xUnit for tests.
- Rust: stable toolchain via rustup (not yet installed; free), Axum 0.8, Tokio, Serde,
  tower-http for CORS and static files.
- No costs. GitHub Actions runs on the private repository within the free monthly minutes.
- Delphi cannot be built on GitHub's hosted runners, so Delphi checks are local only and
  the README says so.

## Approaches considered

**Where the shared data lives** (the main choice; Dmitry accepted the proposed one):

1. **A read-only JSON file shared by all three apps (chosen).** `data/customers.json` is
   loaded at start-up. It needs no database driver in Delphi, C# or Rust, and fixtures
   cannot drift because every app reads the same file. Restart an app to reload it.
2. SQLite shared by all three. Rejected for now: release 1 never writes, and adding drivers
   to three stacks costs more than it shows. Revisit when a feature first writes data
   (orders, amendments, stock).
3. Data seeded separately inside each app. Rejected: the three copies would drift, which
   defeats the parity checks.

**How the ports relate:** the brief requires each implementation to be written
independently from the agreed rules and cases. A shared library or generated code would
remove the point of the comparison.

## Credit rules

All amounts are whole cents (64-bit integers) in every implementation.

- **Balance owed** = sum of invoices whose status is `open`, minus sum of payments whose
  status is `cleared`. Invoices with status `cancelled` are ignored. Payments with status
  `pending` are not subtracted. Payments apply to the account, not to individual invoices.
  An invoice that has been paid stays `open`. The cleared payment that paid it is what
  reduces the balance, so there is no `paid` status.
- **Pending payments** = sum of payments with status `pending`. Shown for information only.
- **Available credit** = credit limit minus balance owed. It can exceed the limit (the
  customer is in credit) and can be negative (the account is already over its limit).
  Neither case is clamped.
- **Decision**: `approve` if order total is less than or equal to available credit;
  otherwise `hold`.
- **Shortfall** = order total minus available credit when held; 0 when approved.

### Order total input

The order total arrives as text and must match `^[0-9]{1,9}(\.[0-9]{1,2})?$` exactly: no
sign, no `$`, no thousands separators, no surrounding spaces, at most two decimals, at most
999,999,999.99. `2500` means 250000 cents and `2500.5` means 250050 cents. Anything else,
or a value of zero, is the input error `INVALID_ORDER_TOTAL`. The order total is checked
before the customer is looked up, so an invalid total for an unknown customer is
`INVALID_ORDER_TOTAL`.

An unknown customer id is `CUSTOMER_NOT_FOUND`.

### Reason codes and clerk text

| Decision | `reasonCode` | `reasonText` |
|---|---|---|
| approve | `WITHIN_AVAILABLE_CREDIT` | `Approved: order is within available credit of {available}.` |
| hold | `EXCEEDS_AVAILABLE_CREDIT` | `Held: order exceeds available credit of {available} by {shortfall}.` |

On a hold only, when pending payments are above zero, append
` {pending} in pending payments not yet counted.` (with a leading space).

Money in text is formatted as `$` + digits with comma thousands separators + `.` + two
decimals. Negative values put the minus sign before the `$`: `-$200.00`. Zero is `$0.00`.

The checks compare `reasonText` exactly, so the formatting is part of the parity test.

## Synthetic data (`data/customers.json`)

Amounts in cents.

| Id | Name | Limit | Invoices | Payments | Owed | Pending | Available |
|---|---|---|---|---|---|---|---|
| C001 | Harbour Foods | 500000 | INV-1001 320000 open; INV-1002 80000 open; INV-1003 100000 cancelled | PAY-2001 150000 cleared; PAY-2002 70000 pending | 250000 | 70000 | 250000 |
| C002 | Ridgeway Catering | 300000 | none | none | 0 | 0 | 300000 |
| C003 | Copper Kettle Café | 0 | none | none | 0 | 0 | 0 |
| C004 | Northgate Grocers | 200000 | INV-4001 50000 open | PAY-4001 80000 cleared | -30000 | 0 | 230000 |
| C005 | Lakeside Deli | 100000 | INV-5001 100000 open | PAY-5001 25000 pending | 100000 | 25000 | 0 |
| C006 | Eastside Wholesale | 100000 | INV-6001 70000 open; INV-6002 50000 open | none | 120000 | 0 | -20000 |

C003's name contains `é` on purpose, to check UTF-8 handling end to end.

File shape:

```json
{
  "customers": [
    {
      "id": "C001",
      "name": "Harbour Foods",
      "creditLimitCents": 500000,
      "invoices": [ { "id": "INV-1001", "amountCents": 320000, "status": "open" } ],
      "payments": [ { "id": "PAY-2001", "amountCents": 150000, "status": "cleared" } ]
    }
  ]
}
```

## Shared cases (`spec/credit-check-cases.json`)

These are the frozen expectations. A later correction is added as a dated amendment in this
document and in the cases file. Expected answers are never edited silently.

Successful cases (status 200). Shortfall is 0 unless shown.

| Case | Customer | Input | Order cents | Decision | Available | Shortfall | reasonText |
|---|---|---|---|---|---|---|---|
| CC-01 within limit | C001 | `1000.00` | 100000 | approve | 250000 | | Approved: order is within available credit of $2,500.00. |
| CC-02 exactly at limit | C001 | `2500.00` | 250000 | approve | 250000 | | Approved: order is within available credit of $2,500.00. |
| CC-03 one cent over | C001 | `2500.01` | 250001 | hold | 250000 | 1 | Held: order exceeds available credit of $2,500.00 by $0.01. $700.00 in pending payments not yet counted. |
| CC-04 pending-payment trap | C001 | `3000.00` | 300000 | hold | 250000 | 50000 | Held: order exceeds available credit of $2,500.00 by $500.00. $700.00 in pending payments not yet counted. |
| CC-05 cancelled-invoice trap | C001 | `2000.00` | 200000 | approve | 250000 | | Approved: order is within available credit of $2,500.00. |
| CC-06 whole dollars | C001 | `2500` | 250000 | approve | 250000 | | Approved: order is within available credit of $2,500.00. |
| CC-07 one decimal | C001 | `2500.5` | 250050 | hold | 250000 | 50 | Held: order exceeds available credit of $2,500.00 by $0.50. $700.00 in pending payments not yet counted. |
| CC-08 no invoices, at limit | C002 | `3000.00` | 300000 | approve | 300000 | | Approved: order is within available credit of $3,000.00. |
| CC-09 no invoices, one cent over | C002 | `3000.01` | 300001 | hold | 300000 | 1 | Held: order exceeds available credit of $3,000.00 by $0.01. |
| CC-10 zero limit | C003 | `0.01` | 1 | hold | 0 | 1 | Held: order exceeds available credit of $0.00 by $0.01. |
| CC-11 customer in credit | C004 | `2300.00` | 230000 | approve | 230000 | | Approved: order is within available credit of $2,300.00. |
| CC-12 owed equals limit | C005 | `0.01` | 1 | hold | 0 | 1 | Held: order exceeds available credit of $0.00 by $0.01. $250.00 in pending payments not yet counted. |
| CC-13 already over limit | C006 | `0.01` | 1 | hold | -20000 | 20001 | Held: order exceeds available credit of -$200.00 by $200.01. |

Every successful case also checks `customerId`, `customerName`, `creditLimitCents`,
`balanceOwedCents` and `pendingPaymentsCents` against the data table above.

Error cases:

| Case | Customer | Input | Status | error.code |
|---|---|---|---|---|
| CC-14 zero | C001 | `0.00` | 400 | INVALID_ORDER_TOTAL |
| CC-15 negative | C001 | `-5.00` | 400 | INVALID_ORDER_TOTAL |
| CC-16 three decimals | C001 | `10.001` | 400 | INVALID_ORDER_TOTAL |
| CC-17 thousands separator | C001 | `1,000.00` | 400 | INVALID_ORDER_TOTAL |
| CC-18 empty | C001 | (empty string) | 400 | INVALID_ORDER_TOTAL |
| CC-19 too large | C001 | `1000000000.00` | 400 | INVALID_ORDER_TOTAL |
| CC-20 unknown customer | C999 | `10.00` | 404 | CUSTOMER_NOT_FOUND |
| CC-21 both wrong | C999 | `abc` | 400 | INVALID_ORDER_TOTAL |

What the two traps catch:

- **CC-04:** counting the pending $700.00 as cleared makes balance owed 180000 and available
  320000, so the order is wrongly approved. This is the planned failure demonstration.
- **CC-05:** counting the cancelled $1,000.00 invoice makes available 150000, so the order
  is wrongly held.

## API contract (C# and Rust, identical)

C# listens on `http://localhost:5101`, Rust on `http://localhost:5102`.

`GET /api/customers` returns 200:

```json
[ { "id": "C001", "name": "Harbour Foods", "creditLimitCents": 500000,
    "balanceOwedCents": 250000, "pendingPaymentsCents": 70000 } ]
```

The customers come in file order. This lets the screen show the summary line before a check
is run.

`POST /api/credit-checks` with body `{"customerId":"C001","orderTotal":"2500.01"}` returns
200:

```json
{
  "customerId": "C001",
  "customerName": "Harbour Foods",
  "creditLimitCents": 500000,
  "balanceOwedCents": 250000,
  "pendingPaymentsCents": 70000,
  "availableCreditCents": 250000,
  "orderTotalCents": 250001,
  "decision": "hold",
  "reasonCode": "EXCEEDS_AVAILABLE_CREDIT",
  "reasonText": "Held: order exceeds available credit of $2,500.00 by $0.01. $700.00 in pending payments not yet counted.",
  "shortfallCents": 1
}
```

Errors return 400 or 404 with `{"error":{"code":"INVALID_ORDER_TOTAL","message":"..."}}`.
The `message` is free text and is not compared. A body that isn't JSON, or that lacks
`customerId` or `orderTotal` (or has them as non-strings), is a 400 with code
`INVALID_REQUEST`. This isn't one of the shared cases; each API covers it in its own tests.

Responses are UTF-8 JSON. Both APIs allow CORS from `http://localhost:5101` and
`http://localhost:5102`, so the page served by one can call the other. Both serve the
shared `web/` folder at `/`.

## Delphi application

Two programs share the same units:

- `delphi/src/CreditRules.pas`: pure rules. It parses the order total, calculates owed,
  pending, available and the decision, and formats money and the reason text. It has no UI
  and no file access.
- `delphi/src/CustomerData.pas`: loads `customers.json` with `System.JSON`.
- `delphi/WholesaleOrderDesk.dpr` with `delphi/src/MainForm.pas/.dfm`: the VCL desktop app.
- `delphi/CreditCheckCli.dpr`: the console entry point for the checks. It is a separate
  console program because a VCL (GUI) program has no usable standard output.
- `delphi/tests/CreditRulesTests.dpr`: DUnitX tests (DUnitX ships with 10.2) for parsing
  and money formatting.

Command line: `CreditCheckCli.exe --data <path-to-customers.json> <customerId> <orderTotal>`.
It writes exactly one JSON document to standard output, in UTF-8 without a BOM: the same
success body or error body as the API. Exit codes: 0 means success (the API's 200), 2 means
input error (400), 3 means customer not found (404), 1 means anything else (bad arguments,
unreadable data file).

Screen (one form):

```
┌ Credit check ──────────────────────────────┐
│ Customer   [Harbour Foods (C001)     ▼]    │
│ Limit $5,000.00  Owed $2,500.00            │
│ Pending payments $700.00 (not counted)     │
│ Order total [ 2500.01 ]   [ Check ]        │
│────────────────────────────────────────────│
│ Available credit  $2,500.00                │
│ HOLD                                       │
│ Held: order exceeds available credit of    │
│ $2,500.00 by $0.01. $700.00 in pending     │
│ payments not yet counted.                  │
└────────────────────────────────────────────┘
```

Flow:
1. The form loads the data file at start. By default this is `data\customers.json`, found
   by walking up from the exe's folder; it can be overridden with `--data`.
2. Picking a customer fills the summary line and clears any previous result.
3. Check (or Enter) runs the rules. The result shows the decision in large text, coloured
   green for approve and amber for hold, followed by the exact `reasonText`.
4. An invalid order total shows the error message under the field and no decision.

## Browser page (`web/`)

`index.html` plus `app.js` and `styles.css`, with no framework and no build step. The
layout mirrors the Delphi form. A **C# / Rust** switch at the top sets which base URL the
page calls (5101 or 5102) and is remembered in `localStorage`. Changing the switch reloads
the customer list from that backend. The page shows which backend produced the current
result.

## Checks

`scripts/check.ps1 [-Target delphi|csharp|rust|all]` (PowerShell 7):

- Reads `spec/credit-check-cases.json`.
- Delphi: runs `CreditCheckCli.exe` once per case and maps the exit code to a status.
  C# and Rust: POSTs to the running API. If the API isn't reachable, that's reported once
  as a target failure, not as 21 case failures.
- Compares the status, and then either every field of the success body or `error.code`.
- Prints one line per case per target, e.g.
  `FAIL csharp CC-04 decision: expected "hold", actual "approve"`, with one line per
  differing field, followed by a summary count per target. It exits non-zero if anything
  failed.

Language unit tests sit alongside: xUnit in C#, `cargo test` in Rust, DUnitX in Delphi.
They cover the parsing and formatting edge cases in more depth. The shared cases remain the
parity evidence.

### Failure demonstration

`scripts/demo-pending-bug.ps1`:

1. Copies `csharp/` into a scratch folder outside the repo.
2. Changes the single line in the C# rules that filters cleared payments, so that pending
   payments count too. The C# rules keep that filter on one recognisable line, so the edit
   is a plain text replace. The script stops with an error if the line isn't found.
3. Starts the modified API on port 5199 and runs `check.ps1 -Target csharp` against it.
   `check.ps1` takes a `-BaseUrl` override for this, and the copied API is given the repo's
   data file path explicitly.
4. Stops the API and deletes the scratch folder. `main` never contains the bug.

The bug changes every customer who has pending payments (C001 and C005), so exactly eight
cases fail. The demo passes only if this exact set fails and nothing else does
(builder's call, settled during review):

| Case | Fields that differ under the bug |
|---|---|
| CC-01, CC-02, CC-05, CC-06 | `balanceOwedCents` (180000), `availableCreditCents` (320000), `reasonText` (still approved, but showing $3,200.00) |
| CC-03, CC-04, CC-07 | `balanceOwedCents`, `availableCreditCents`, `decision` (wrongly approved), `reasonCode`, `reasonText`, `shortfallCents` (0) |
| CC-12 | `balanceOwedCents` (75000), `availableCreditCents` (25000), `decision` (wrongly approved), `reasonCode`, `reasonText`, `shortfallCents` (0) |

The script's summary leads with CC-04, the headline case: a $3,000.00 order approved
against $2,500.00 of real available credit.

## Running it locally

Shown in the README:

```powershell
./scripts/build-delphi.ps1        # dcc32 --no-config; outputs to delphi/bin (git-ignored)
dotnet run --project csharp/src/WholesaleOrderDesk.Api   # :5101
cargo run --manifest-path rust/Cargo.toml                # :5102
./scripts/check.ps1 -Target all
./scripts/demo-pending-bug.ps1
```

`scripts/check-all.ps1` is a convenience script. It builds Delphi, starts both APIs in the
background, runs all checks, and stops the APIs.

GitHub Actions (on push and pull request) runs two jobs on `ubuntu-latest`. The C# job runs
the xUnit tests, starts the API and runs `check.ps1 -Target csharp`. The Rust job runs
`cargo test`, starts the API and runs `check.ps1 -Target rust`.

## Repository layout

```
data/customers.json
spec/credit-check-cases.json
delphi/  (src/, tests/, *.dpr; bin/ git-ignored)
csharp/  (src/WholesaleOrderDesk.Core, src/WholesaleOrderDesk.Api, tests/WholesaleOrderDesk.Tests)
rust/    (one crate: lib for the rules, bin for the Axum server)
web/
scripts/
docs/
```

## Build order and done

1. Data file and cases file, checked against the tables in this document.
2. Delphi: rules, CLI, DUnitX tests, form. `check.ps1 -Target delphi` passes all 21 cases.
3. C#: core, API, tests. It passes all 21 cases, and the failure demo shows CC-04 failing.
4. Rust: rules, Axum API, tests. It passes all 21 cases. The browser page works against
   both backends.
5. README with run steps and screenshots of synthetic data only, plus CI green on GitHub.

Release 1 is done when `check-all.ps1` reports 21 out of 21 passing for each of Delphi,
C# and Rust on this machine, the failure demo reports exactly the eight failing cases and
fields above, and CI is green for C# and Rust.

The GitHub repository already exists, is private and is empty:
`DmitryLyubaev/wholesale-order-desk`. CI needs only the workflow file. Repo-local git
identity is set to `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>`.

## Left to the builder

- Internal structure of each implementation beyond the units and projects named above.
- Exact visual styling of the form and the page, within the layout shown.
- Exact free-text error messages.
- Exact JSON indentation. The checks compare parsed values, not text.

## Amendments

- 29 November 2026 (release 2): `spec/credit-check-cases.json` gains a top-level `amendments`
  array. CC-01 to CC-21 gain `asOfDate` 2026-12-01 and the four release 2 response fields,
  with decisions, amounts and `reasonText` unchanged, and CC-22 to CC-38 are added. See
  `docs/superpowers/specs/2026-11-29-overdue-hold-design.md`.
