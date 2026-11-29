# Release 2: Overdue-Invoice Hold Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the overdue-invoice hold to the existing Delphi, C# and Rust credit checks, with the shared cases extended to 38 and a second failure demo, so all three apps still give identical answers.

**Architecture:**
- **Shared files first.** The data file and cases file are amended, and the checker learns `asOfDate`.
- **Each language, in turn,** gains three pieces: an ISO-date parser and day count, a separate overdue unit that allocates cleared payments oldest first and summarises what is overdue, and an amended credit check that composes it with the release 1 credit rule.
- **Each shell then exposes `asOfDate`:** the CLI, the form, both APIs and the page.

**Tech Stack:** unchanged from release 1. Delphi 10.2 `dcc32`, .NET 10, Rust stable (GNU host, `Cargo.lock` pins kept, **no new crates**), plain HTML/JS, PowerShell 7.

**Spec:** `docs/superpowers/specs/2026-11-29-overdue-hold-design.md`. It builds on `docs/superpowers/specs/2026-11-29-credit-check-design.md`. Release 2's data tables, case tables, reason-text templates and demo failure sets are authoritative. Copy their values exactly.

## Global Constraints

- **Money and existing rules.** Everything in release 1's constraints still holds: integer cents, ASCII-only order-total grammar, locale-free money text, exact checker comparison.
- **Date grammar:** `^[0-9]{4}-[0-9]{2}-[0-9]{2}$` with ASCII digits only, a real Gregorian date, and year 1–9999. Parsing must not depend on the machine locale.
- **Days past due** = day number of `asOfDate` minus day number of `dueDate`. An invoice is overdue when it has an unpaid amount > 0 **and** is more than 30 days past due.
- **Allocation:**
  - The cleared total is the sum of `cleared` payments, computed in **one function per language**. Balance owed and allocation both use it.
  - Open invoices are sorted by (`dueDate`, `id` ordinal) ascending, and each absorbs `min(remaining, amount)`.
  - Cancelled invoices are ignored. Pending payments are never allocated.
- **Oldest overdue invoice:** the overdue invoice with the smallest (`dueDate`, `id`), chosen **independently of the allocation sort**. It must not reuse the allocation's sort line.
- **Decision:**
  - `holdReasons` order is `OVERDUE_INVOICE` (if overdue > 0), then `EXCEEDS_AVAILABLE_CREDIT` (if order > available).
  - `decision` is `hold` if any reason applies, otherwise `approve`.
  - `reasonCode` = `holdReasons[0]`, or `WITHIN_AVAILABLE_CREDIT` on approve.
  - `shortfallCents` = order − available if order > available, else 0.
- **Reason text,** sentences joined by single spaces:
  - Approve: `Approved: order is within available credit of {available}.`
  - Overdue: `Held: {overdue} overdue; oldest unpaid invoice {invoiceId} is {days} days past due.`
  - Credit only: `Held: order exceeds available credit of {available} by {shortfall}.`
  - Credit after overdue: `It also exceeds available credit of {available} by {shortfall}.`
  - Last, on any hold with pending > 0: `{pending} in pending payments not yet counted.`
- **Response (15 fields):** the release 1 eleven, plus `holdReasons` (array, `[]` on approve), `overdueCents`, `oldestOverdueInvoiceId` (string or `null`) and `oldestOverdueDays` (integer or `null`). Nulls are written explicitly.
- **Request:**
  - `asOfDate` is optional. If present and not a string (including JSON `null`), the response is 400 `INVALID_REQUEST`. If it is a string that fails the grammar, the response is 400 `INVALID_AS_OF_DATE`.
  - Validation order: request shape, order total, as-of date, customer.
- **Default date when `asOfDate` is omitted:** the **UTC** calendar date in all three implementations (see Ruling P1).
- **CLI:** `CreditCheckCli.exe --data <path> [--as-of <YYYY-MM-DD>] <customerId> <orderTotal>`. Exit codes: 2 for `INVALID_ORDER_TOTAL` or `INVALID_AS_OF_DATE`, 3 for not found. `--as-of ""` is an invalid date.
- **Data:** every invoice has `dueDate`. A missing or invalid `dueDate` is a load error naming the invoice.
- **Demo hook lines,** each occurring exactly once:
  - C#: `p.Status == PaymentStatus.Cleared`, in `CreditRules.ClearedPaymentsCents`.
  - Rust: `open.sort_by(|a, b| (day_number(&a.due_date), &a.id).cmp(&(day_number(&b.due_date), &b.id)));`, in `rust/src/overdue.rs`.
- **Ports:** C# 5101, Rust 5102, demo 1 5199, demo 2 5198.
- **Git:** identity `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>`, already set. Branch `release-2-overdue-hold`, already created; the design is commit `5530bf9`.

### Ruling P1: default date is UTC, not local

The design says "the server uses its own local calendar date". Rust's standard library has no local time zone, and adding `chrono` or `time` with a clock would pull in the Windows crates this machine's GNU toolchain cannot build.

All three implementations therefore use the **UTC** calendar date when `asOfDate` is omitted, and the README says so:
- C# uses `DateTime.UtcNow`.
- Rust uses days since the Unix epoch from `SystemTime`.
- Delphi uses `TTimeZone.Local.ToUniversalTime(Now)`.

The screens send the local date explicitly, so a clerk never sees the difference. Only the shared case with no date (CC-28) exercises the default, and its answer does not depend on the date.

### Shared date tables (every language's unit tests)

**Valid dates:** `2026-12-01`, `2028-02-29`, `2000-02-29`, `0001-01-01`, `9999-12-31`.

**Invalid dates:**

| Kind | Inputs |
|---|---|
| Empty | `""` |
| Not a real date | `2027-02-29`, `1900-02-29`, `2026-02-30` |
| Out-of-range parts | `2026-13-01`, `2026-00-10`, `2026-12-00`, `0000-01-01` |
| Wrong shape | `2026-12-1`, `2026/12/01`, `20261201`, `2026-12-01T00:00` |
| Surrounding spaces | `" 2026-12-01"`, `"2026-12-01 "` |
| Full-width digits | `"２０２６-12-01"` |

**Day differences (from → to = days):**

| From | To | Days |
|---|---|---|
| 2026-11-20 | 2026-12-21 | 31 |
| 2026-11-20 | 2026-12-20 | 30 |
| 2026-11-10 | 2026-12-11 | 31 |
| 2026-11-12 | 2027-01-15 | 64 |
| 2026-10-01 | 2026-12-01 | 61 |
| 2028-02-28 | 2028-03-01 | 2 |
| 2027-02-28 | 2027-03-01 | 1 |
| 2026-12-21 | 2026-11-20 | −31 |

### Shared overdue tables (every language's unit tests)

Each customer below is built in code.

| Test | Customer | asOf | Expected |
|---|---|---|---|
| C001 oldest first | C001 from the spec | 2026-12-21 | overdue 250000, oldest INV-1001 at 31 days |
| C001 at 30 days | C001 from the spec | 2026-12-20 | overdue 0, no oldest |
| C001 paid invoice | C001 from the spec | 2026-12-11 | overdue 0 (INV-1002 is 31 days past due but fully paid) |
| Tie on due date | invoices `B` 100 and `A` 100, both due 2026-01-01, cleared 100 | 2026-12-01 | overdue 100, oldest `B` (A is allocated first by id) |
| In credit | invoice 100 due 2026-01-01, cleared 500 | 2026-12-01 | overdue 0 |
| Not yet due | invoice 100 due 2026-12-15, no payments | 2026-12-01 | overdue 0 (days −14) |
| Cancelled | cancelled invoice 100 due 2026-01-01 | 2026-12-01 | overdue 0 |

## Review Focus

1. **Due date on or after the as-of date** (days ≤ 0) must never count as overdue. Pinned by the "not yet due" row, in Tasks 2, 4 and 6.
2. **Two invoices with the same due date** must allocate and pick the oldest in the same order in all three languages. Pinned by the "tie on due date" row.
3. **A customer in credit** (cleared total above open invoices) must give no negative unpaid amounts and no overdue. Pinned by the "in credit" row.
4. **Odd dates** (year 0000, month 13, day 00, 1900-02-29 against 2000-02-29, full-width digits) must be rejected or accepted identically everywhere. Pinned by the shared date tables.
5. **`asOfDate: null` or `asOfDate: 20261201` (a number)** in an API body must return `INVALID_REQUEST`, not be treated as omitted. Pinned in the API tests of Tasks 5 and 7.

---

### Task 1: Amended data, 38 frozen cases, both demo expectation files, checker support

**Files:**
- Modify: `data/customers.json`, `spec/credit-check-cases.json`, `spec/demo-pending-bug-expected.json`, `scripts/check.ps1`, `scripts/tests/fake-cli.ps1`, `scripts/tests/test-check.ps1`, `docs/superpowers/specs/2026-11-29-credit-check-design.md` (append an "Amendments" section only)
- Create: `spec/demo-newest-first-expected.json`
- Modify (count assertions only, 6 → 7):
  - `delphi/tests/CreditRulesTestCases.pas:244-249`
  - `csharp/tests/WholesaleOrderDesk.Tests/CustomerStoreTests.cs:15-20`
  - `csharp/tests/WholesaleOrderDesk.Tests/ApiTests.cs:85-90`
  - `rust/src/data.rs:44`
  - `rust/tests/api.rs:109-114`

  Rename "Six" test names to "Seven".

**Interfaces:**
- Produces:
  - The cases file has a top-level `amendments` array plus `cases`, which hold CC-01..CC-38 in order. Each case's `request` may contain `asOfDate`; CC-28 omits it.
  - `check.ps1`:
    - It forwards `request.asOfDate` when present: as a JSON field to the APIs, and as `--as-of <value>` to the CLI, including an empty value.
    - Arrays and `null` compare as JSON values, with element-by-element exact comparison for arrays.
    - The `-ResultJson` shape is unchanged.

- [ ] **Step 1: Amend `data/customers.json`**

Add `dueDate` to every invoice exactly as in the spec's due-date table. Append C007 Westfield Provisions (INV-7001 and INV-7002, PAY-7001) exactly as specified. Keep UTF-8 without a BOM.

- [ ] **Step 2: Amend `spec/credit-check-cases.json`**

- Add the `amendments` entry, with the exact text from the spec.
- Give CC-01..CC-21 `"asOfDate": "2026-12-01"`.
- Give every one of their 200 bodies `holdReasons`, `overdueCents: 0`, `oldestOverdueInvoiceId: null` and `oldestOverdueDays: null`. `holdReasons` is `[]` on approve, `["EXCEEDS_AVAILABLE_CREDIT"]` on hold.
- Append CC-22..CC-38 from the spec's tables, with all 15 fields for every 200 case.

Every value comes from the spec's tables; do not recompute.

- [ ] **Step 3: Write both demo expectation files**

- `spec/demo-pending-bug-expected.json`: exactly the spec's 13-case table, target `csharp`.
- `spec/demo-newest-first-expected.json`: exactly the spec's 5-case table, target `rust`.

Both use the existing `{"failures":[{"target","case","field"}]}` shape.

- [ ] **Step 4: Append the dated Amendments section to the release 1 design**

Two or three lines: the date, what changed in the cases file, and a pointer to the release 2 design. Nothing else in that file changes.

- [ ] **Step 5: Write the failing checker self-tests**

`fake-cli.ps1` matches a case on (`customerId`, `orderTotal`, `asOfDate`, where omitted ≠ empty). It accepts `--as-of`.

`test-check.ps1` adds three things:
1. A clean run over 38 cases expects `delphi: 38/38 passed`.
2. A mutation `FAKE_REASONS=CC-25` drops the second `holdReasons` entry. It must produce exactly `FAIL delphi CC-25 holdReasons: expected ["OVERDUE_INVOICE","EXCEEDS_AVAILABLE_CREDIT"], actual ["OVERDUE_INVOICE"]`.
3. A mutation `FAKE_NULL=CC-24` sets `oldestOverdueInvoiceId` to `null`. It must produce exactly `FAIL delphi CC-24 oldestOverdueInvoiceId: expected "INV-1001", actual null`.

Update every existing count from 21 to 38.

- [ ] **Step 6: Run to see them fail**

Run: `pwsh scripts/tests/test-check.ps1`
Expected: it throws. Either `check.ps1` drops `--as-of`, or the array/null comparison is wrong (the current `Get-Prop` unrolls `[]` to `$null`).

- [ ] **Step 7: Fix `scripts/check.ps1`**

- Return property values without unrolling (`return ,$p.Value`).
- Compare arrays by count and then element by element with `-cne`.
- Forward `asOfDate` to the APIs and as `--as-of` to the CLI.
- Change the per-target summary denominator to the number of cases in the file.

- [ ] **Step 8: Run the checker self-test and all three unit suites**

Run each of these:
- `pwsh scripts/tests/test-check.ps1`
- `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe`
- `dotnet test csharp`
- `cargo test --manifest-path rust/Cargo.toml --locked`

Expected: all pass. The loaders ignore the new `dueDate` key, and only the count assertions changed.

Running the shared cases against the real apps is **expected to fail** until each language's task lands. Do not run it as a gate here.

- [ ] **Step 9: Commit**

```bash
git add data spec scripts docs delphi/tests csharp/tests rust/src/data.rs rust/tests/api.rs
git commit -m "Amend data and cases for release 2 and teach the checker asOfDate"
```

---

### Task 2: Delphi date parsing, overdue unit and amended credit check (CLI passes 38/38)

**Files:**
- Create: `delphi/src/IsoDates.pas`, `delphi/src/OverdueRules.pas`
- Modify:
  - `delphi/src/CreditRules.pas` (add `DueDate` to `TInvoice`, `ClearedPaymentsCents`, new result fields, `CheckCredit` signature)
  - `delphi/src/CustomerData.pas` (read `dueDate`)
  - `delphi/src/CreditCheckJson.pas` (the four new fields, including `null`s)
  - `delphi/CreditCheckCli.dpr` (`--as-of`)
  - `delphi/src/MainForm.pas:132` (pass today's date, so the form keeps compiling; Task 3 adds the field)
  - `delphi/tests/CreditRulesTestCases.pas`, `delphi/tests/CreditRulesTests.dpr`

**Interfaces:**
- Produces:

```pascal
// IsoDates
type TIsoDate = record Year, Month, Day: Integer; end;
function TryParseIsoDate(const Text: string; out D: TIsoDate): Boolean;
function DayNumber(const D: TIsoDate): Int64;          // days since a fixed epoch; only differences matter
function IsoDateFromDateTime(Value: TDateTime): TIsoDate;
function TodayUtc: TIsoDate;                            // Ruling P1
// OverdueRules (interface uses CreditRules; CreditRules uses OverdueRules in implementation)
type TOverdueSummary = record OverdueCents: Int64; HasOldest: Boolean; OldestInvoiceId: string; OldestDays: Integer; end;
function SummariseOverdue(const Customer: TCustomer; const AsOf: TIsoDate): TOverdueSummary;
// CreditRules (changed)
//   TInvoice gains DueDate: TIsoDate
//   TCreditCheckResult gains HoldReasons: TArray<string>; OverdueCents: Int64;
//                            HasOldestOverdue: Boolean; OldestOverdueInvoiceId: string; OldestOverdueDays: Integer
function ClearedPaymentsCents(const Customer: TCustomer): Int64;
function CheckCredit(const Customer: TCustomer; OrderTotalCents: Int64; const AsOf: TIsoDate): TCreditCheckResult;
```

- [ ] **Step 1: Write the failing DUnitX tests**

- `TIsoDateTests`: every row of the shared date tables (valid, invalid, day differences).
- `TOverdueTests`: every row of the shared overdue tables.
- `TCheckTests`: update the existing assertions to pass `AsOf` = 2026-12-01. Their texts are unchanged; also assert `Length(HoldReasons)`.
- Add a CC-25 check: C001, 300000, as of 2026-12-21. Assert the exact both-reasons text, `HoldReasons = [OVERDUE_INVOICE, EXCEEDS_AVAILABLE_CREDIT]` and shortfall 50000.
- `TLoaderTests`: assert that a missing `dueDate` raises an `ECustomerDataError` naming the invoice id.

- [ ] **Step 2: Build the tests to see them fail**

Run: `pwsh scripts/build-delphi.ps1 -Project tests`
Expected: `F1026 File not found: 'IsoDates.pas'`.

- [ ] **Step 3: Implement**

- `DayNumber` uses the civil-from-days algorithm on `Int64`, not `TDateTime`.
- `TryParseIsoDate` is a hand-written ASCII scan plus a Gregorian validity check.
- `SummariseOverdue` copies the open invoices and sorts the copy by (`DayNumber(DueDate)`, `Id`) with ordinal comparison. It walks the copy using `ClearedPaymentsCents`, then picks the oldest overdue invoice in a separate loop.
- `BalanceOwedCents` must use `ClearedPaymentsCents`.

- [ ] **Step 4: Run the tests, then the shared cases against the CLI**

Run: `pwsh scripts/build-delphi.ps1; delphi/bin/CreditRulesTests.exe; pwsh scripts/check.ps1 -Target delphi`
Expected: DUnitX reports 0 failures, then `delphi: 38/38 passed`.

- [ ] **Step 5: Commit**

```bash
git add delphi
git commit -m "Add Delphi overdue rule with oldest-first allocation"
```

---

### Task 3: Delphi form "As of" field

**Files:**
- Modify: `delphi/src/MainForm.pas`, `delphi/src/MainForm.dfm`

**Interfaces:**
- Consumes: `CheckCredit(Customer, OrderTotalCents, AsOf)` and `IsoDateFromDateTime` from Task 2.

- [ ] **Step 1: Add `dtAsOf: TDateTimePicker` beside the order total**

The picker uses short date format and defaults to `Date` (local today) on creation. The Check button passes `IsoDateFromDateTime(dtAsOf.Date)`. The result area shows the decision label (`HOLD` for any hold) and the full `reasonText`, word-wrapped. Make sure the label has room for the longest case text (CC-25).

- [ ] **Step 2: Build and smoke-test**

Run: `pwsh scripts/build-delphi.ps1 -Project app`
Then launch, drive and capture the form as in release 1:
- Use Win32 messages to set C001, total `3000.00` and the As of date 21/12/2026.
- Click Check, then capture with `PrintWindow`.
- View the image and confirm the CC-25 text in full.
- Save the capture as `docs/screenshots/delphi-overdue.png` only if it is verified. Otherwise report it as parked.

- [ ] **Step 3: Commit**

```bash
git add delphi docs/screenshots
git commit -m "Add As of date to the Delphi credit check form"
```

---

### Task 4: C# core: dates, overdue rule, amended check

**Files:**
- Create: `csharp/src/WholesaleOrderDesk.Core/AsOfDate.cs`, `csharp/src/WholesaleOrderDesk.Core/OverdueRules.cs`
- Modify:
  - `Models.cs` (`Invoice` gains `DateOnly DueDate`; `CreditCheckResult` gains four members)
  - `CreditRules.cs` (`ClearedPaymentsCents` holds the demo hook; `Check` gains `asOf`)
  - `CustomerStore.cs` (reads `dueDate`)
- Test: `csharp/tests/WholesaleOrderDesk.Tests/AsOfDateTests.cs`, `OverdueRulesTests.cs`, plus updates to `CreditRulesTests.cs` and `CustomerStoreTests.cs`

**Interfaces:**
- Produces:

```csharp
public static class AsOfDate {
    public static bool TryParse(string? text, out DateOnly date);   // ASCII grammar + Gregorian; no culture
    public static DateOnly TodayUtc();                              // Ruling P1
}
public sealed record OverdueSummary(long OverdueCents, string? OldestInvoiceId, int? OldestDays);
public static class OverdueRules { public static OverdueSummary Summarise(Customer c, DateOnly asOf); }
// Invoice(string Id, long AmountCents, InvoiceStatus Status, DateOnly DueDate)
// CreditCheckResult(...release 1 eleven..., IReadOnlyList<string> HoldReasons, long OverdueCents,
//                   string? OldestOverdueInvoiceId, int? OldestOverdueDays)
public static long CreditRules.ClearedPaymentsCents(Customer c);   // contains `p.Status == PaymentStatus.Cleared` exactly once
public static CreditCheckResult CreditRules.Check(Customer c, long orderTotalCents, DateOnly asOf);
```

- [ ] **Step 1: Write the failing tests**

- Theories over the shared date tables and the shared overdue tables.
- Update the credit tests to pass 2026-12-01, and add the CC-25 assertion as in Task 2.
- A loader test for a missing `dueDate`.

- [ ] **Step 2: Run them to see them fail**

Run: `dotnet test csharp`
Expected: compile errors for the missing `AsOfDate` and `OverdueRules`.

- [ ] **Step 3: Implement**

- `AsOfDate.TryParse` checks ASCII digits and shape first, then uses `DateOnly.TryParseExact("yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None)`.
- Days are `asOf.DayNumber - due.DayNumber`.
- `BalanceOwedCents` and `OverdueRules` both call `ClearedPaymentsCents`.
- The oldest overdue invoice is picked with a separate `MinBy` / ordered query, not the allocation's ordered list.

- [ ] **Step 4: Run the tests to see them pass**

Run: `dotnet test csharp`
Expected: `Passed!`, 0 warnings. API tests that call the old signature are fixed in Task 5. If they block compilation, make the minimal signature update in `CreditCheckEndpoints.cs` here: pass `AsOfDate.TodayUtc()`.

- [ ] **Step 5: Commit**

```bash
git add csharp
git commit -m "Add C# overdue rule with oldest-first allocation"
```

---

### Task 5: C# API `asOfDate`, parity run, demo 1 amended

**Files:**
- Modify: `csharp/src/WholesaleOrderDesk.Api/CreditCheckEndpoints.cs`, `csharp/tests/WholesaleOrderDesk.Tests/ApiTests.cs`, `scripts/demo-pending-bug.ps1` (only if its summary assumes 21 cases)

**Interfaces:**
- Consumes: `AsOfDate.TryParse` and `TodayUtc`, `CreditRules.Check(c, total, asOf)`.
- Produces: the release 2 contract on :5101.

- [ ] **Step 1: Write the failing API tests**

- CC-25 over HTTP: 200 with exactly 15 fields, and `holdReasons` equal to `["OVERDUE_INVOICE","EXCEEDS_AVAILABLE_CREDIT"]`.
- `asOfDate: "2027-02-29"` returns 400 `INVALID_AS_OF_DATE`.
- `asOfDate: null` and `asOfDate: 20261201` return 400 `INVALID_REQUEST`.
- `orderTotal: "abc"` with a bad date returns `INVALID_ORDER_TOTAL`.
- Customer C999 with a bad date returns `INVALID_AS_OF_DATE`.
- An approve case has `oldestOverdueInvoiceId` present and `null` in the raw JSON.

- [ ] **Step 2: Run them to see them fail**

Run: `dotnet test csharp`
Expected: the new tests fail.

- [ ] **Step 3: Implement the request parsing and response**

`TryReadRequest` treats `asOfDate` as optional. A present non-string is `INVALID_REQUEST`. The validation order is the spec's. Serialization writes `null`s (no `WhenWritingNull` ignore).

- [ ] **Step 4: Run the tests, the shared cases and demo 1**

Run `dotnet test csharp`. Then start the API in the background and run `pwsh scripts/check.ps1 -Target csharp -WaitSeconds 120`. Stop the API. Then run `pwsh scripts/demo-pending-bug.ps1`.
Expected: `Passed!`, then `csharp: 38/38 passed`, then `Demo passed: exactly the expected 13 cases failed` (or the script's equivalent wording with the new count).

- [ ] **Step 5: Commit**

```bash
git add csharp scripts
git commit -m "Add asOfDate to the C# API and amend the pending-payment demo"
```

---

### Task 6: Rust library: dates, overdue rule, amended check

**Files:**
- Create: `rust/src/date.rs`, `rust/src/overdue.rs`
- Modify: `rust/src/lib.rs`, `rust/src/rules.rs`, `rust/src/data.rs`

**Interfaces:**
- Produces:

```rust
// date
#[derive(Clone, Copy, Debug, PartialEq, Eq)] pub struct IsoDate { pub year: i32, pub month: u32, pub day: u32 }
pub fn parse_iso_date(text: &str) -> Option<IsoDate>;
pub fn day_number(d: &IsoDate) -> i64;
pub fn today_utc() -> IsoDate;                               // Ruling P1, from SystemTime
// overdue
pub struct OverdueSummary { pub overdue_cents: i64, pub oldest: Option<(String, i64)> }
pub fn summarise_overdue(c: &Customer, as_of: &IsoDate) -> OverdueSummary;
// rules (changed)
//   Invoice gains `pub due_date: IsoDate` (serde: parsed from "dueDate" via parse_iso_date; invalid → load error)
//   CreditCheckResult gains hold_reasons: Vec<&'static str>, overdue_cents: i64,
//                          oldest_overdue_invoice_id: Option<String>, oldest_overdue_days: Option<i64>   (camelCase, nulls serialized)
pub fn cleared_payments_cents(c: &Customer) -> i64;
pub fn check_credit(c: &Customer, order_total_cents: i64, as_of: &IsoDate) -> CreditCheckResult;
```

- [ ] **Step 1: Write the failing tests**

- Table tests over the shared date tables and the shared overdue tables.
- Update the rules tests to pass 2026-12-01, and add CC-25.
- A data test for a missing `dueDate`.
- Update the serialization key-set test to the exact 15 keys.

- [ ] **Step 2: Run them to see them fail**

Run: `cargo test --manifest-path rust/Cargo.toml --locked`
Expected: compile errors.

- [ ] **Step 3: Implement**

- `overdue.rs` collects the open invoices into `open: Vec<&Invoice>` and sorts with **exactly** the demo hook line from the Global Constraints. It walks with `cleared_payments_cents`.
- The oldest overdue invoice is picked with `iter().filter(...).min_by_key(|i| (day_number(&i.due_date), i.id.clone()))` or an equivalent that does not contain the hook text.
- Add no new crates. `Cargo.lock` must stay unchanged.

- [ ] **Step 4: Run the tests to see them pass**

Run: `cargo test --manifest-path rust/Cargo.toml --locked`
Expected: `test result: ok`, 0 warnings. As in Task 4, a minimal signature fix in `api.rs` is allowed here: pass `today_utc()`.

- [ ] **Step 5: Commit**

```bash
git add rust
git commit -m "Add Rust overdue rule with oldest-first allocation"
```

---

### Task 7: Rust API `asOfDate`, parity run, demo 2

**Files:**
- Modify: `rust/src/api.rs`, `rust/tests/api.rs`
- Create: `scripts/demo-newest-first-bug.ps1`

**Interfaces:**
- Consumes: `parse_iso_date`, `today_utc`, `check_credit(c, total, as_of)`.
- Produces: the release 2 contract on :5102. `demo-newest-first-bug.ps1` mirrors `demo-pending-bug.ps1`'s structure and safety. The differences:
  - It copies `rust/`.
  - It replaces the hook line with `open.sort_by(|a, b| (day_number(&b.due_date), &b.id).cmp(&(day_number(&a.due_date), &a.id)));`, and throws unless the hook occurs exactly once.
  - It builds with `cargo build --locked`, setting `CARGO_TARGET_DIR` inside the scratch copy.
  - It runs on 5198, with quoted `--data`/`--web` paths.
  - It compares against `spec/demo-newest-first-expected.json` and prints CC-22 first.
  - Its last line is `Demo passed: exactly the expected 5 cases failed`.

- [ ] **Step 1: Write the failing API tests**

Mirror Task 5, Step 1 exactly.

- [ ] **Step 2: Run them to see them fail**

Run: `cargo test --manifest-path rust/Cargo.toml --locked --test api`
Expected: the new tests fail.

- [ ] **Step 3: Implement the `asOfDate` handling**

Use the same optional/non-string/grammar rules and validation order as C#.

- [ ] **Step 4: Run the tests, the shared cases, the full parity run and demo 2**

Run `cargo test --locked`. Then start the Rust API in the background and run `pwsh scripts/check.ps1 -Target rust -WaitSeconds 120`. Stop the API. Then run `pwsh scripts/demo-newest-first-bug.ps1`. Then build Delphi and start both APIs for `pwsh scripts/check.ps1 -Target all -WaitSeconds 120`, and stop the APIs afterwards.
Expected:
- `rust: 38/38 passed`
- `Demo passed: exactly the expected 5 cases failed`
- `delphi: 38/38 passed`, `csharp: 38/38 passed`, `rust: 38/38 passed`

- [ ] **Step 5: Commit**

```bash
git add rust scripts
git commit -m "Add asOfDate to the Rust API and the newest-first allocation demo"
```

---

### Task 8: Browser page "As of" field

**Files:**
- Modify: `web/index.html`, `web/app.js`, `web/styles.css`

**Interfaces:**
- Consumes: the release 2 contract on 5101 and 5102.

- [ ] **Step 1: Add the date field**

- Add `<input type="date" id="asOf">` beside the order total. It defaults to the **local** date, built from `getFullYear` / `getMonth` / `getDate` (not `toISOString`, which is UTC).
- Send it as `asOfDate`.
- A 400 with `INVALID_AS_OF_DATE` shows exactly `Enter a valid date (YYYY-MM-DD).` If the date input is empty, send `""` so the server answers with that code.
- The result shows `reasonText` verbatim. `HOLD` applies to any hold.

- [ ] **Step 2: Check it over HTTP and with an ad-hoc Node check**

As in release 1, confirm the new `app.js` is served by both APIs. Run an ad-hoc Node check of the local-date default function. Leave the API processes stopped. The controller checks the page in a real browser (CC-25 on both backends).

- [ ] **Step 3: Commit**

```bash
git add web
git commit -m "Add As of date to the browser page"
```

---

### Task 9: check-all runs both demos; README release 2

**Files:**
- Modify: `scripts/check-all.ps1`, `README.md`

**Interfaces:**
- Consumes: every script above.

- [ ] **Step 1: Make `check-all.ps1` run both demos**

After the shared cases, `check-all.ps1` stops its APIs and then runs `demo-pending-bug.ps1` and `demo-newest-first-bug.ps1`. Either demo failing makes the script fail. Ports 5198 and 5199 get the same "must be free" check as 5101 and 5102.

- [ ] **Step 2: Run it**

Run: `pwsh scripts/check-all.ps1`
Expected:
- `delphi: 38/38 passed`, `csharp: 38/38 passed`, `rust: 38/38 passed`
- both `Demo passed` lines
- exit code 0, and nothing left listening on 5101, 5102, 5198 or 5199

- [ ] **Step 3: Update `README.md`**

- Add the release 2 scope: the overdue rule, oldest-first allocation, both reasons, and the as-of date (with the UTC default per Ruling P1).
- Describe the 38 cases as defined in the cases file, and mention the dated amendment.
- Describe both demos.
- Add a dated measured-results line taken from Step 2's real output.
- Remove the overdue rule from "Later releases".
- Add `docs/screenshots/delphi-overdue.png` and the web capture if they exist.

Keep the "defined vs measured" separation.

- [ ] **Step 4: Commit**

```bash
git add scripts/check-all.ps1 README.md docs/screenshots
git commit -m "Run both demos in check-all and document release 2"
```

The controller pushes the branch, checks CI (both jobs at 38/38), captures the web screenshot, and opens the PR.
