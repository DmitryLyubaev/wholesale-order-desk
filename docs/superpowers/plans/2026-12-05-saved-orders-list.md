# Release 10: list a customer's saved orders — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Store each saved order's as-of date as its order date, and list one customer's saved orders (newest first, open and cancelled) in Delphi, C# and Rust and on both screens, where picking one loads it.

**Architecture:** Each store gains a nullable `order_date` text column, added in place to older files when they are opened, written by save only. A new read, one snapshot per stack, returns the customer's orders with their date, state, total and lines in the design's order. C# and Rust serve it at `GET /api/customers/{customerId}/orders`; Delphi prints it for `--orders <customerId>`. Both screens show a "Saved orders" drop-down whose pick loads the order through the existing Load path.

**Tech Stack:** Delphi 10.2 (FireDAC SQLite, DUnitX), C# .NET 10 minimal API (xUnit, `WebApplicationFactory`), Rust (Axum, rusqlite, serde, tokio tests), plain JS page, PowerShell 7 scripts.

**Spec:** `docs/superpowers/specs/2026-12-05-saved-orders-list-design.md` (builds on the release 1–9 designs in the same folder).

## Global Constraints

- Original code and synthetic data only. No workplace details in source, commits, tests, screenshots or demos.
- Commits as `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>` (set repo-locally); every message ends with a blank line and `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Do not push.
- No new dependencies. SQL stays within SQLite 3.9. Delphi builds with the RAD Studio 10.2 compiler on this machine via `scripts/build-delphi.ps1`.
- Untouched: `POST /api/credit-checks`, the 102 cases, OS-01 to OS-27, and the save, amend, preview, cancel and saved-order read answers (`GET /api/orders/{id}` gains no field).
- Order date: the as-of date the save's check used (`asOfDate`, or today UTC when absent), stored as `YYYY-MM-DD` text; amend and cancel never change it; orders from older files have none.
- Older files: opening a file whose `orders` table has no `order_date` adds it (`ALTER TABLE orders ADD COLUMN order_date TEXT`) inside a write transaction that re-checks first, so two programs opening one older file at once add it once. Nothing else changes.
- List element, in this field order: `{ "orderId": n, "orderDate": "YYYY-MM-DD" | null, "cancelled": b, "orderTotalCents": n, "lines": [ { "productId": s, "quantity": n } ] }`; `orderDate` is written as `null`, never omitted. `cancelled`, `orderTotalCents` and `lines` equal the saved-order read's.
- List order: `order_date IS NULL, order_date DESC, order_id DESC` (newest date first, undated last, then higher number first); lines by `line_no`.
- Route `GET /api/customers/{customerId}/orders`: 200 with the array (`[]` for none); unknown id → `404 CUSTOMER_NOT_FOUND` with the existing message (`No customer with id '{id}'.`), matched exactly as the existing lookup.
- Delphi `--orders <customerId>` with `--db`: prints the array, exit 0; unknown customer exit 3 with the existing not-found output; `--orders` without `--db` or with `--save`, `--amend`, `--order`, `--cancel` or a plain check: exit 1.
- Screens: drop-down labelled `Saved orders`; prompt item `Pick a saved order`; with none, `No saved orders` (disabled); page fetch failure `Saved orders unavailable` (disabled). Item text `{n} · {date} · {open|cancelled} · {money} · {lines}`, date `D Mon YYYY` with English month abbreviations (`3 Dec 2026`) from a fixed formatter (never the locale), `—` (U+2014) when undated; lines `P001 × 58` (× is U+00D7), joined with `, `, first two then ` +{k} more`. The separators ` · ` use U+00B7.
- Each existing demo hook line still occurs exactly once in its stack.
- Delphi form drivers (screenshots) may send only WM_SETTEXT, WM_GETTEXT, BM_CLICK, CB_SETCURSEL, WM_COMMAND/CBN_SELCHANGE (control ID masked to 16 bits) and WM_CLOSE, and only to their own process.
- Ports: C# 5101, Rust 5102; demos use 5193–5199 (demo 10 is 5193).

## Review Focus

1. **Two programs opening one release 9 file at once**: both open; the column is added once; no "duplicate column" error. Pinned in Tasks 2, 4 and 5 by a test that opens an older file twice (the re-check inside the write transaction is the guard; reviewers check it is inside).
2. **An older file with orders**: a clerk upgrades and opens yesterday's file. Expected: every old order is listed with no date, after any order saved since. Pinned in Tasks 2, 4 and 5.
3. **An order with three or more lines on the screens**: expected `P001 × 20, P003 × 5 +1 more`, lines in line order. Pinned by the formatter tests in Tasks 3 and 7.
4. **A list gone stale** (another program cancelled or saved meanwhile): picking a since-cancelled order loads it as cancelled; Load refreshes the list. Pinned by the screen checks in Tasks 3 and 7.
5. **An amendment saved later with a different as-of date**: the order keeps its first date and its place in the list. Pinned in Tasks 2, 4 and 5.

---

### Task 1: Scenarios, checker and demo expectations

**Files:**
- Modify: `spec/order-scenarios.json` (OS-28..OS-30, third `amendments` entry)
- Modify: `scripts/check.ps1` (step `list`), `scripts/tests/fake-cli.ps1`, `scripts/tests/test-check.ps1`
- Create: `spec/demo-listed-by-number-expected.json`

**Interfaces:**
- Produces: step kind `list` = `{ "action": "list", "customerId": "C002", "expect": { "status": 200, "body": [ … ] } }` or `{ …, "expect": { "status": 404, "errorCode": "CUSTOMER_NOT_FOUND" } }`. API: `GET {base}/api/customers/{customerId}/orders`. Delphi: `--data … --products … --db … --orders <customerId>`; exit 0 → 200, 3 → 404.

- [ ] **Step 1: Write OS-28..OS-30** exactly as the design's table, every field written out, list elements in the Global Constraints' field order. Save bodies are computed by a throwaway script from `data/*.json` and the release 3–8 rules (not committed); the design records the amounts and texts (OS-28: 21000; 19990 with `$2,790.00 ($210.00 on open orders)`; 15750 with available 259010. OS-29: 9995; 11994. OS-30: C002 7996; C004 P003 "5" 9995 `Approved: order is within available credit of $2,300.00.`). Add `{ "date": "2026-12-05", "release": 10, "summary": "OS-28..OS-30 added, with the list step kind. OS-01..OS-27 unchanged." }`.
- [ ] **Step 2: Extend `test-check.ps1`'s guard first**: 30 scenarios; actions include `list`; a 200 `list` body is an array whose elements have exactly the five fields; clean-run expectations `… 102/102 cases, 30/30 scenarios`. Add a fake mutation `FAKE_LIST_BY_NUMBER` (the fake lists by order number, newest first) that must report OS-28 failing and OS-29, OS-30 passing.
- [ ] **Step 3: Run** `pwsh -NoProfile -File scripts/tests/test-check.ps1`. Expected: FAIL.
- [ ] **Step 4: Implement** `list` in `Invoke-CliStep` and `Invoke-ApiStep`, and array bodies in the comparison (parse with `ConvertFrom-Json -NoEnumerate` so `[]` and one-element arrays stay arrays; compare length, then each element as objects are compared, reporting paths like `body[1].orderDate`). Teach `fake-cli.ps1` `--orders` (lists from its own state in the design's order; `FAKE_LIST_BY_NUMBER` flips the order). Update `check.ps1`'s header comment.
- [ ] **Step 5: Run the self-test.** Expected: `check.ps1 self-test passed`.
- [ ] **Step 6: Write `demo-listed-by-number-expected.json`** (target `csharp`): every field that fails when the list is ordered by `order_id DESC` alone — by the design, OS-28's list step only (elements 0 and 1 swap: every differing field of `body[0]` and `body[1]`). Check with the throwaway script; record field and step counts.
- [ ] **Step 7: Commit** — "Add release 10 scenarios, the list step and demo 10 expectations".

### Task 2: Delphi order date, list and command line

**Files:**
- Modify: `delphi/src/OrderStore.pas`, `delphi/src/SavedOrders.pas`, `delphi/src/IsoDates.pas`, `delphi/CreditCheckCli.dpr`
- Test: `delphi/tests/SavedOrderTests.pas`

**Interfaces:**
- Produces in `OrderStore`: `TListedOrder = record OrderId: Int64; OrderDate: string { '' when none }; Cancelled: Boolean; OrderTotalCents: Int64; Lines: TArray<TStoredLine>; end;`, `function ListOrders(const CustomerId: string): TArray<TListedOrder>;` (one SELECT, no transaction of its own, as `OpenOrders`), and `SaveOrder(const CustomerId: string; OrderTotalCents: Int64; const Lines: TArray<TStoredLine>; const OrderDate: string): Int64`. In `IsoDates`: `function IsoDateText(const D: TIsoDate): string;` (`YYYY-MM-DD`) if no such function exists.

- [ ] **Step 1: Write the failing tests** in `TOrderStoreTests` (C002 unless stated):
  - `SaveStoresTheAsOfDate`: save as of 2026-12-03 → `ListOrders('C002')[0].OrderDate = '2026-12-03'`.
  - `ListIsNewestDateFirstThenHigherNumber`: OS-28's and OS-29's saves → orders in the design's order; a cancelled order is listed with `Cancelled = True`.
  - `ListHoldsOnlyThatCustomersOrders`: C002 and C004 saves → each list holds only its own; `ListOrders('C003')` is empty.
  - `ListMatchesTheSavedOrderRead`: for each listed order, total, lines (in order) and cancelled equal `TryLoadOrder`'s.
  - `AmendmentKeepsTheOrderDate`: save as of 2026-12-01, `AmendSavedOrder` as of 2026-12-05 → date still `2026-12-01`, total and lines amended.
  - `OlderFileGainsTheColumnAndListsUndatedOrdersLast`: create a file with the release 9 schema (the three CREATE TABLE statements without `order_date`) holding order 1; open a `TOrderStore` on it twice (the second open changes nothing and raises nothing); save order 2 as of 2026-12-01 → list is [2 dated, 1 undated].
- [ ] **Step 2: Build and run** (`scripts/build-delphi.ps1`, `delphi/bin/CreditRulesTests.exe`). Expected: compile errors.
- [ ] **Step 3: Implement.** The column check and `ALTER TABLE` in `TOrderStore.Create` after the CREATE TABLE statements, inside `StartWrite`/`CommitWrite` with the check repeated inside. `SaveOrder` writes the date; `ReplaceOrder` and `CancelOrder` never touch it. `SaveCheckedOrder` (in `SavedOrders`) passes `IsoDateText(AsOf)`. `ListOrders` is one SELECT joining `orders`, `order_lines` and `cancelled_orders`, ordered as Global Constraints, folded into records.
- [ ] **Step 4: Command line.** `--orders <customerId>` (requires `--db`; any combination named in Global Constraints exits 1; it needs its own parser rule, since `--orders C002` today parses as a plain check and exits 2). Unknown customer (looked up in `--data`) → the existing not-found output, exit 3. Otherwise print the array (Global Constraints' field order, `null` for no date) and exit 0.
- [ ] **Step 5: Build and run the tests.** Expected: all pass (237 + 6). `pwsh -NoProfile -File scripts/check.ps1 -Target delphi -CliPath delphi/bin/CreditCheckCli.exe` → `delphi: 102/102 cases, 30/30 scenarios`; demos 3, 6 and 9 pass unchanged.
- [ ] **Step 6: Commit** — "Store the order date and list a customer's orders in Delphi".

### Task 3: Delphi form — Saved orders drop-down

**Files:**
- Create: `delphi/src/OrderListText.pas`; Modify: `delphi/src/MainForm.pas` (and its `.dfm`), the form and test project files that list units
- Test: `delphi/tests/OrderListTextTests.pas` (registered with the test runner)
- Create: `docs/screenshots/delphi-saved-orders.png`

**Interfaces:**
- Consumes: `TListedOrder`, `ListOrders` (Task 2), `FormatMoney` (`CreditRules`).
- Produces in `OrderListText`: `function OrderDateText(const IsoText: string): string;` (`'3 Dec 2026'`, `'—'` for `''`) and `function SavedOrderText(const O: TListedOrder): string;`.

- [ ] **Step 1: Write the failing tests**: `OrderDateText('2026-12-03') = '3 Dec 2026'`, `('2026-01-15') = '15 Jan 2026'`, `('') = #$2014`; `SavedOrderText` of order 3, 2026-12-03, open, 19990, [P003 10] = `'3 · 3 Dec 2026 · open · $199.90 · P003 × 10'` (with U+00B7 and U+00D7 written as `#$00B7`/`#$00D7`); a cancelled undated order with lines P001 20, P003 5, P002 1 → `'1 · — · cancelled · … · P001 × 20, P003 × 5 +1 more'`.
- [ ] **Step 2: Build and run.** Expected: compile errors.
- [ ] **Step 3: Implement** `OrderListText` (month names from a fixed array, not `FormatSettings`), and on the form a `TComboBox` `cbSavedOrders` (style `csDropDownList`) with label `Saved orders` under the customer. `RefreshSavedOrders` fills it (prompt item first; `No saved orders` and disabled when empty) and is called when the customer changes, after a save that stored an order, an amendment that saved, a cancellation, and a Load that answered. Its `OnChange` (index > 0) puts the order number in `edOrderNumber`, runs `btnLoadOrderClick`, then sets the index back to 0.
- [ ] **Step 4: Build, run the tests, and drive the form** (allowed messages only). Prepare a scratch data folder (copies of `data/*.json`) whose `orders-delphi.db` holds OS-28's three orders, made with the CLI (`--save … --as-of …`), plus order 2 cancelled. Select C002 → the drop-down lists 2, 3, 1 with their dates; select order 3 (`CB_SETCURSEL` + `CBN_SELCHANGE`) → the form loads order 3 as Load order does and the drop-down shows the prompt. Save the capture with the drop-down's items visible if the driver can open it, else after the pick, as `docs/screenshots/delphi-saved-orders.png`. Delete the scratch folder.
- [ ] **Step 5: Commit** — "Pick a saved order from a list on the Delphi form".

### Task 4: C# order date and list route

**Files:**
- Modify: `csharp/src/WholesaleOrderDesk.Api/OrderStore.cs`, `OrderEndpoints.cs` (or `CreditCheckEndpoints.cs` beside `/api/customers`)
- Test: `csharp/tests/WholesaleOrderDesk.Tests/OrderApiTests.cs`, the store tests file

**Interfaces:**
- Produces: `public sealed record ListedOrder(long OrderId, string? OrderDate, bool Cancelled, long OrderTotalCents, IReadOnlyList<StoredLine> Lines);`, `IReadOnlyList<ListedOrder> ListOrders(string customerId)` on `OrderTransaction` and on `OrderStore` (in `InReadTransaction`), and `Save(string customerId, long orderTotalCents, IReadOnlyList<StoredLine> lines, string orderDate)`.
- Pinned for demo 10: the list query's ORDER BY sits on its own source line, exactly `" ORDER BY o.order_date IS NULL, o.order_date DESC, o.order_id DESC, l.line_no"`, once in `csharp/`.

- [ ] **Step 1: Write the failing tests**: the six of Task 2 at store level (names as there), and at the route: `ListAnswersTheCustomersOrdersNewestFirst` (OS-28 through the API, body text equal to the expected array, `"orderDate":null` present for an undated order made by opening an older file through the factory's `DbPath`), `ListOfUnknownCustomerIs404` (`C099` and `c002`), `ListOfCustomerWithNoOrdersIsEmpty` (`[]`), and `ListTakesNoWriteLock` (hold `BEGIN IMMEDIATE` on a separate `Pooling=False` connection; list answers 200 in under 2 s by `Stopwatch`; roll back in `finally`).
- [ ] **Step 2: Run** `dotnet test csharp/tests/WholesaleOrderDesk.Tests --filter "FullyQualifiedName~List|FullyQualifiedName~OrderDate|FullyQualifiedName~OlderFile"`. Expected: FAIL.
- [ ] **Step 3: Implement** the column in `EnsureCreated` (Global Constraints' rule), the date on `Save` (the endpoint passes the resolved as-of date's ISO text), `ListOrders` (one query, as pinned), and the route `GET /api/customers/{customerId}/orders` using `FindCustomer` for the 404.
- [ ] **Step 4: Run** the full suite (all pass), the checker against the API on 5101 (`csharp: 102/102 cases, 30/30 scenarios`), and demos 1, 4 and 7 (unchanged sets).
- [ ] **Step 5: Commit** — "Store the order date and list a customer's orders in C#".

### Task 5: Rust order date and list route

**Files:**
- Modify: `rust/src/orders.rs`, `rust/src/api.rs`
- Test: `rust/tests/api.rs`, the store tests in `rust/src/orders.rs` or `rust/tests/`

**Interfaces:**
- Produces: `#[derive(Serialize)] #[serde(rename_all = "camelCase")] pub struct ListedOrder { pub order_id: i64, pub order_date: Option<String>, pub cancelled: bool, pub order_total_cents: i64, pub lines: Vec<StoredLine> }` (`None` serializes as `null`), `pub fn list_orders(&self, customer_id: &str) -> rusqlite::Result<Vec<ListedOrder>>` on `OrderTransaction` and `OrderStore` (in `in_read_transaction`), and `save(…, order_date: &str)`.

- [ ] **Step 1: Write the failing tests**, the same as Task 4 in snake_case (`list_takes_no_write_lock` with `Instant` and a drop guard releasing the blocking connection).
- [ ] **Step 2: Run** `cargo test` in `rust/`. Expected: the new tests fail.
- [ ] **Step 3: Implement** as Task 4: the column in `open`/`open_in_memory`'s schema setup, the date on save, `list_orders`, and the route registered beside `/api/customers`. The demo 2, 5 and 8 hook lines are unchanged.
- [ ] **Step 4: Run** `cargo test` (all pass), the checker on 5102 (`rust: 102/102 cases, 30/30 scenarios`), demos 2, 5 and 8 (unchanged sets).
- [ ] **Step 5: Commit** — "Store the order date and list a customer's orders in Rust".

### Task 6: Demo 10 (C#) — orders listed by number, not by date

**Files:**
- Create: `scripts/demo-listed-by-number-bug.ps1`

**Interfaces:**
- Consumes: the pinned line from Task 4 and `spec/demo-listed-by-number-expected.json` from Task 1.

- [ ] **Step 1: Write the script** on the pattern of `scripts/demo-held-order-saved-bug.ps1` (port parameter default 5193): copy `csharp/` to a scratch folder; require exactly one occurrence of the pinned line and replace it with `" ORDER BY o.order_id DESC, l.line_no"`; run the copy's API on 5193 with a scratch db and `--allow-reset`; run the checker; print the OS-28 failures first as the headline; pass only if the failures equal the expectation file exactly; stop the API and remove the scratch folder in `finally`. Header comment states the field and step counts.
- [ ] **Step 2: Run it.** Expected: `Demo passed: exactly the expected N steps failed`; `git status` clean apart from the script; nothing left on 5193.
- [ ] **Step 3: Commit** — "Add demo 10: orders listed by number, not by date".

### Task 7: Browser page — Saved orders drop-down

**Files:**
- Modify: `web/index.html`, `web/app.js`, `web/styles.css` if needed
- Create: `docs/screenshots/web-saved-orders.jpg`

**Interfaces:**
- Produces exported helpers `orderDateText(iso)` and `savedOrderText(order)` with exactly Task 3's outputs for the same inputs.

- [ ] **Step 1: Check the helpers in Node first** (`node -e` requiring `web/app.js`, or the repo's Node check if one exists): Task 3's cases, plus `orderDateText(null) === "—"`. Expected: FAIL (not exported).
- [ ] **Step 2: Implement** the `<select id="saved-orders">` with label `Saved orders` under the customer, `refreshSavedOrders()` (an order request under `blockPage`, fetched on the same events as Task 3; `Saved orders unavailable` and disabled on any failure), and the pick (sets the order number input, runs the existing load, returns to the prompt). The helpers use a fixed month array.
- [ ] **Step 3: Check in a headless browser** (Edge, as release 9; no installs) against C# 5101 and Rust 5102 with scratch databases seeded through the API with OS-28's saves and order 2 cancelled: the list reads 2, 3, 1 with the design's texts; picking 3 loads it and returns to the prompt; picking 2 shows `Order 2 is cancelled.` with no amendment; after a save the list gains the order; while the list request is in flight every input and button is disabled; with the API stopped the drop-down shows `Saved orders unavailable`. Save the C# capture as `docs/screenshots/web-saved-orders.jpg`.
- [ ] **Step 4: Commit** — "Pick a saved order from a list on the browser page".

### Task 8: check-all, README, measured run

**Files:**
- Modify: `scripts/check-all.ps1`, `README.md`

- [ ] **Step 1: `check-all.ps1`.** Add 5193 to the free-port checks; run `demo-listed-by-number-bug.ps1` after demo 9; add the CLI steps `--orders without --db exits 1` (`--data … --products … --orders C002`) and `--orders with --save exits 1` (`--db <scratch> --save C002 --orders C002 --line P001 1`), each with a scratch db cleaned in `finally`; update the header comment.
- [ ] **Step 2: README.** A release 10 section (order date rule, older files, the route and its answer, `--orders`, the screens, OS-28..OS-30, demo 10), the opening paragraph's scenario count (30 as of release 10), "Later releases", the two screenshots with accurate captions, the demo 10 entry (C#, port 5193, its counts), and a truthful "Not proven for release 10" paragraph (Delphi and demos on this machine only; screens driven by script; hand checks Dmitry's; hosted CI not yet run).
- [ ] **Step 3: Run** `pwsh -NoProfile -File scripts/check-all.ps1` (about 8–9 minutes). Expected: exit 0; `delphi`, `csharp` and `rust` each `102/102 cases, 30/30 scenarios`; all ten demos `Demo passed`. Record the measured results as release 9's are.
- [ ] **Step 4: Commit** — "Run demo 10 in check-all and document release 10".
