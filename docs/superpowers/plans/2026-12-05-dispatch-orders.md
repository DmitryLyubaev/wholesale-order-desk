# Release 11: dispatch an order — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the clerk dispatch a saved open order in Delphi, C# and Rust and on both screens; a dispatched order's stock leaves for good and its total becomes an open invoice `ORD-{n}`, due 30 days after dispatch, that the unchanged release 1 and 2 rules count.

**Architecture:** Each store gains a `dispatched_orders` table (created on open, like `cancelled_orders`). The existing open-orders read grows two figures, the checked customer's dispatched orders as invoices and every customer's dispatched quantities, and the rules add those invoices to the customer and take those quantities off the catalogue before anything else runs. A dispatch is one write transaction: load, state, date, stock on hand, insert. C# and Rust serve `POST /api/orders/{id}/dispatch` and compute `GET /api/customers`' owed figure per request; Delphi adds `--dispatch` and the form button.

**Tech Stack:** Delphi 10.2 (FireDAC SQLite, DUnitX), C# .NET 10 minimal API (xUnit, `WebApplicationFactory`), Rust (Axum, rusqlite, serde, tokio tests), plain JS page, PowerShell 7 scripts.

**Spec:** `docs/superpowers/specs/2026-12-05-dispatch-orders-design.md` (builds on the release 1–10 designs in the same folder).

## Global Constraints

- Original code and synthetic data only. No workplace details in source, commits, tests, screenshots or demos.
- Commits as `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>` (set repo-locally); every message ends with a blank line and `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Do not push.
- No new dependencies. SQL stays within SQLite 3.9. Delphi builds with the RAD Studio 10.2 compiler on this machine via `scripts/build-delphi.ps1`. `data/*.json` is never written.
- Table: `CREATE TABLE IF NOT EXISTS dispatched_orders (order_id INTEGER PRIMARY KEY REFERENCES orders(order_id), dispatch_date TEXT NOT NULL)`; Reset deletes from all four tables. Open = in neither `cancelled_orders` nor `dispatched_orders`.
- A dispatched order of the checked customer is the invoice `{ id "ORD-{n}" (no padding), amountCents = order_total_cents, status open, dueDate = dispatch_date + 30 days }`, appended to the customer's invoices before the release 1 and 2 rules run, unchanged. Stock available = max(0, catalogue − dispatchedQuantity(p) − openQuantity(p)), taken off before allocation. The "{z} on open orders" texts count open orders only. With no dispatched orders every answer equals release 10's.
- Route `POST /api/orders/{orderId}/dispatch`, body `{}` or `{ "asOfDate": "YYYY-MM-DD" }`; date default as a save's. Validation order: 415 `UNSUPPORTED_MEDIA_TYPE`; 400 `INVALID_REQUEST` (not an object, any other field, non-string `asOfDate`); 400 `INVALID_AS_OF_DATE`; 404 `ORDER_NOT_FOUND`; 409 `ORDER_CANCELLED`; 409 `ORDER_DISPATCHED`; 409 `DISPATCH_BEFORE_ORDER_DATE` (dispatch date < `order_date`; undated orders never); 409 `NOT_ENOUGH_STOCK` (per product, the order's summed quantity > catalogue − dispatchedQuantity). Success: 200 with the read body.
- Messages (fixed now, never changed): `ORDER_DISPATCHED` → `That order is dispatched.`; `DISPATCH_BEFORE_ORDER_DATE` → `The dispatch date is before the order date.`; `NOT_ENOUGH_STOCK` → `Not enough stock to dispatch order {n}: {p} ({o} ordered, {h} on hand).` naming the first short product in product id order.
- Amend, preview and cancel of a dispatched order: `409 ORDER_DISPATCHED` at the point release 8 answers `ORDER_CANCELLED`.
- Read body and list elements gain `"dispatchDate": "YYYY-MM-DD" | null` right after `"cancelled"`, written as `null`, never omitted. The read body gains no other field (`order_date` stays out of it).
- `GET /api/customers`: same fields; `balanceOwedCents` includes the customer's dispatched invoices, computed per request in one read transaction (no write lock).
- Delphi: `--db <p> [--as-of <d>] --dispatch <orderId>` prints the read body, exit 0; 2 for a 400, 3 for `ORDER_NOT_FOUND`, 4 for any 409. `--dispatch` without `--db`, or with `--line`, `--save`, `--amend`, `--cancel`, `--order`, `--orders` or `--allow-partial`: exit 1.
- Screens: button `Dispatch order`, enabled while a saved open order is loaded; prompt `Dispatch order {n}? It cannot be undone.`; success `Order {n} dispatched.` (lines refilled from the read body, amendment ends); `Order {n} is dispatched.` on load of a dispatched order and on any `ORDER_DISPATCHED`; other dispatch errors show the message and keep the order loaded; list state word `dispatched`; Owed includes dispatched orders and is refreshed after a dispatch and a reset.
- Each existing demo hook line still occurs exactly once in its stack; demo 2's sort line also sorts the dispatched invoices (they are in the same list).
- Delphi form drivers may send only WM_SETTEXT, WM_GETTEXT, BM_CLICK, CB_SETCURSEL, WM_COMMAND/CBN_SELCHANGE (control ID masked to 16 bits) and WM_CLOSE, and only to their own process. The confirmation dialog is answered with BM_CLICK on its Yes button found in the driver's own process.
- Ports: C# 5101, Rust 5102; demos 5192–5199 (demo 11 is 5192).

## Review Focus

1. **Two dispatches at once that each fit but together exceed stock** (two windows, 40 + 30 of P001 with 60 on hand): one succeeds, the other is `NOT_ENOUGH_STOCK`. Pinned by concurrency tests in Tasks 4 and 5 (two dispatches in parallel through the API on one database file) and a Delphi store test in Task 2 (second store on the same file).
2. **An order saved before release 10** (no order date): dispatchable on any date, and listed/read with its dispatch date. Pinned in Tasks 2, 4 and 5 by the older-file tests (a release 10 file without `dispatched_orders` also gains it on open).
3. **A check dated before the dispatch**: the invoice still counts in the balance owed and is not overdue (negative days past due). Pinned by a rules test in Tasks 2, 4 and 5.
4. **One product split across two lines** (P001 30 + P001 31 with 60 on hand): dispatch refused, naming `P001 (61 ordered, 60 on hand)`. Pinned in Tasks 2, 4 and 5.
5. **Owed after a dispatch on the screens**: C002 shows `Owed $210.00` after OS-31's dispatch, and `$0.00` again after a reset. Pinned by the API tests in Tasks 4 and 5 and the screen checks in Tasks 3 and 7.

---

### Task 1: Scenarios, checker and demo expectations

**Files:**
- Modify: `spec/order-scenarios.json` (`dispatchDate: null` amendment, OS-31..OS-39, an `amendments` entry)
- Modify: `scripts/check.ps1` (step `dispatch`), `scripts/tests/fake-cli.ps1`, `scripts/tests/test-check.ps1`
- Modify: `spec/demo-newest-first-expected.json` (demo 2), `spec/demo-held-order-saved-expected.json` (demo 7), each with a dated amendment entry
- Create: `spec/demo-dispatched-still-open-expected.json`

**Interfaces:**
- Produces: step kind `dispatch` = `{ "action": "dispatch", "orderId": 1, "asOfDate": "2026-12-01", "expect": { "status": 200, "body": { … read body … } } }` or `{ …, "expect": { "status": 409, "errorCode": "NOT_ENOUGH_STOCK" } }`; `asOfDate` optional. API: `POST {base}/api/orders/{orderId}/dispatch` with `Content-Type: application/json` and `{}` or `{ "asOfDate": … }`. Delphi: `--data … --products … --db … [--as-of <d>] --dispatch <orderId>`; exit 0 → 200, 2 → 400, 3 → 404, 4 → 409.

- [ ] **Step 1: Amend OS-01..OS-30**: add `"dispatchDate": null` after `"cancelled"` in every read body and every list element (a throwaway script; nothing else changes). Add `{ "date": "2026-12-05", "release": 11, "summary": "dispatchDate (null) added to reads and lists of OS-01..OS-30; OS-31..OS-39 added, with the dispatch step kind." }`.
- [ ] **Step 2: Write OS-31..OS-39** exactly as the design's table, every field written out. Bodies are computed by a throwaway script (not committed) from `data/*.json` and the release 1–11 rules; the design's figures are already verified (OS-31.3 279000/1000; OS-32.3 allocated 20 short 1; OS-33 due 2026-12-31, approve on 2027-01-30, hold on 2027-01-31 `ORD-1` 31 days 21000; OS-34.3 available 188000, overdue 12000; OS-36 54900 then 54000; OS-37.2 43050).
- [ ] **Step 3: Extend `test-check.ps1`'s guard first**: 39 scenarios; actions include `dispatch`; every read and list body has `dispatchDate`; clean-run expectation `… 102/102 cases, 39/39 scenarios`. Add fake mutation `FAKE_DISPATCHED_STILL_OPEN` (the fake keeps counting dispatched orders as open) that must report OS-31 failing and OS-35, OS-38, OS-39 passing.
- [ ] **Step 4: Run** `pwsh -NoProfile -File scripts/tests/test-check.ps1`. Expected: FAIL.
- [ ] **Step 5: Implement** `dispatch` in `Invoke-CliStep` (exit 4 → 409 for every code; the code is compared from the printed body) and `Invoke-ApiStep`; teach `fake-cli.ps1` `--dispatch` (its own state; the stock and date rules; the mutation). Update `check.ps1`'s header comment.
- [ ] **Step 6: Run the self-test.** Expected: `check.ps1 self-test passed`.
- [ ] **Step 7: Demo expectations** with the throwaway script: re-derive demo 2's set (adds OS-34.3: `oldestOverdueInvoiceId` `INV-4001`, `oldestOverdueDays` 77, `reasonText` naming INV-4001) and demo 7's set (adds OS-32.3/OS-32.4 changes); confirm demos 1, 3–6, 8, 9 and 10 gain nothing; write `demo-dispatched-still-open-expected.json` (target `rust`; headline OS-31.3 `Held: order exceeds available credit of $2,580.00 ($210.00 on open orders) by $220.00.`). Record each file's field and step counts.
- [ ] **Step 8: Commit** — "Add release 11 scenarios, the dispatch step and demo expectations".

### Task 2: Delphi dispatch, dispatched invoices and command line

**Files:**
- Modify: `delphi/src/OrderStore.pas`, `delphi/src/SavedOrders.pas`, `delphi/src/CreditRules.pas`, `delphi/src/IsoDates.pas`, `delphi/src/CreditCheckJson.pas`, `delphi/CreditCheckCli.dpr`
- Test: `delphi/tests/SavedOrderTests.pas`, the credit rules tests file

**Interfaces:**
- Produces in `CreditRules`: `TOpenOrders` gains `DispatchedInvoices: TArray<TInvoice>; DispatchedQuantities: TArray<TOpenQuantity>;` (`NoOpenOrders` leaves both empty); `function WithDispatchedInvoices(const Customer: TCustomer; const Open: TOpenOrders): TCustomer;` used at the top of every check that takes `TOpenOrders`. In `IsoDates`: `function AddDays(const D: TIsoDate; Days: Integer): TIsoDate;`.
- Produces in `OrderStore`: `TStoredOrder` gains `OrderDate: string` (`''` when none) and `DispatchDate: string` (`''` when not dispatched); `TListedOrder` gains `DispatchDate: string`; `OpenOrders(...)` fills the two new fields (invoices for `CustomerId`, quantities for everyone) in the same single statement or snapshot; `procedure MarkDispatched(OrderId: Int64; const DispatchDate: string);` (joins the open write transaction).
- Produces in `SavedOrders`: `TDispatchResult = (drDispatched, drNotFound, drCancelled, drAlreadyDispatched, drBeforeOrderDate, drNotEnoughStock);` and `function DispatchSavedOrder(Store: TOrderStore; OrderId: Int64; const Products: TArray<TProduct>; const DispatchDate: TIsoDate; out Order: TStoredOrder; out Message: string): TDispatchResult;` (one `StartWrite`…`CommitWrite`/`RollbackWrite`; `Message` is the Global Constraints text for the refusals). `function CustomerWithDispatches(Store: TOrderStore; const Customer: TCustomer): TCustomer;` (the form's Owed; the customer unchanged when `Store` is nil).
- `TCancelResult` gains `crDispatched`; `AmendSavedOrder`/`PreviewAmendment` raise new `EStoredOrderDispatched` before the check.

- [ ] **Step 1: Write the failing tests** (C002, 60 of P001, unless stated):
  - `AddDaysCrossesMonthAndYear`: 2026-12-01 + 30 = 2026-12-31; 2026-12-31 + 30 = 2027-01-30; 2028-02-15 + 30 = 2028-03-16.
  - `DispatchedInvoiceJoinsTheBalance`: OS-31's figures through `CheckCredit` with an `OpenOrders` holding `ORD-1` 21000 due 2026-12-31 → available 279000, text without the open-orders note.
  - `DispatchedInvoiceFallsOverdueAt31Days` and `CheckBeforeTheDispatchStillCountsTheInvoice` (as of 2026-11-20: balance 21000, not overdue).
  - `DispatchedInvoicesArePaidOldestFirst`: OS-34.3 on C004 → overdue 12000, oldest `ORD-1`.
  - `DispatchMovesTheOrderFromOpenToInvoice`: save, dispatch → `OpenOrders.CreditCents = 0`, one dispatched invoice, P001 dispatched 20, open 0; read shows `DispatchDate = '2026-12-01'`.
  - `DispatchRefusals`: unknown → `drNotFound`; cancelled → `drCancelled`; twice → `drAlreadyDispatched`; dated 2026-11-30 for an order of 2026-12-01 → `drBeforeOrderDate`; OS-36's 61 → `drNotEnoughStock` with message `Not enough stock to dispatch order 1: P001 (61 ordered, 60 on hand).`; split lines P001 30 + 31 → the same message; nothing stored after any refusal.
  - `OpenOrdersDoNotBlockADispatch`: OS-37's steps.
  - `DispatchedOrderIsFinal`: amend and preview raise `EStoredOrderDispatched`; cancel answers `crDispatched`.
  - `UndatedOrderDispatchesOnAnyDate` and `OlderFileGainsTheDispatchTable`: a release 10 file (four tables' worth minus `dispatched_orders`, one undated order) opens twice without error, then dispatches as of 2020-01-01.
  - `SecondStoreSeesTheFirstDispatch`: two `TOrderStore`s on one file; 40 then 30 of P001 dispatched through each → the second is `drNotEnoughStock`.
  - `CustomerWithDispatchesOwes`: after OS-31's dispatch, `BalanceOwedCents(CustomerWithDispatches(Store, C002)) = 21000`.
  - JSON: the read and list writers emit `"dispatchDate":null` / `"dispatchDate":"2026-12-01"` right after `"cancelled"`.
- [ ] **Step 2: Build and run** (`scripts/build-delphi.ps1`, `delphi/bin/CreditRulesTests.exe`). Expected: compile errors.
- [ ] **Step 3: Implement.** The table in `TOrderStore.Create`; `TryLoadOrder`, `ListOrders` and `OpenOrders` read `dispatched_orders` (open-order sums exclude it); `Reset` deletes it; `DispatchSavedOrder` in the order of Global Constraints; the rules call `WithDispatchedInvoices` and subtract `DispatchedQuantities` where open quantities are subtracted today (the shortage note keeps using open quantities only). Demo 3's, 6's and 9's hook lines unchanged.
- [ ] **Step 4: Command line** `--dispatch` as Global Constraints (its own parser rule; `--as-of` gives the date, default as a save's); error output is the API's error body; exit 4 now for every 409.
- [ ] **Step 5: Build and run the tests.** Expected: all pass. `pwsh -NoProfile -File scripts/check.ps1 -Target delphi -CliPath delphi/bin/CreditCheckCli.exe` → `delphi: 102/102 cases, 39/39 scenarios`; demos 3, 6 and 9 pass unchanged.
- [ ] **Step 6: Commit** — "Dispatch an order in Delphi".

### Task 3: Delphi form — Dispatch order

**Files:**
- Modify: `delphi/src/MainForm.pas` (and its `.dfm`), `delphi/src/OrderListText.pas`
- Test: `delphi/tests/OrderListTextTests.pas`
- Create: `docs/screenshots/delphi-dispatch.png`

**Interfaces:**
- Consumes: `DispatchSavedOrder`, `CustomerWithDispatches`, `EStoredOrderDispatched`, `TListedOrder.DispatchDate` (Task 2).

- [ ] **Step 1: Write the failing test**: `SavedOrderText` of a dispatched order 1, 2026-12-01, 21000, [P001 20] = `'1 · 1 Dec 2026 · dispatched · $210.00 · P001 × 20'` (U+00B7/U+00D7 as `#$00B7`/`#$00D7`); the open and cancelled outputs unchanged.
- [ ] **Step 2: Build and run.** Expected: FAIL.
- [ ] **Step 3: Implement** the state word, and on the form `btnDispatchOrder` (`Dispatch order`, beside Cancel order): enabled exactly when Cancel order is; `MessageDlg` prompt with Yes/No; on `drDispatched` refill the lines from the returned order, end the amendment, show `Order {n} dispatched.`, refresh Owed and the list; `drAlreadyDispatched`/`drCancelled` → `Order {n} is dispatched.`/`Order {n} is cancelled.` and end the amendment; other refusals show `Message` and keep the order loaded. Loading a dispatched order fills customer and lines, starts no amendment, shows `Order {n} is dispatched.`. `EStoredOrderDispatched` from Save amendment/Preview and `crDispatched` from Cancel show `Order {n} is dispatched.` and end the amendment. The summary's Owed uses `CustomerWithDispatches`.
- [ ] **Step 4: Build, run the tests, and drive the form** (allowed messages only) in a scratch data folder: save C002 P001 20 as of 2026-12-01 with the CLI; load order 1; click Dispatch order and Yes → status `Order 1 dispatched.`, Owed `$210.00`, list item `dispatched`, Dispatch and Cancel disabled; load order 1 again → `Order 1 is dispatched.`. Capture after the dispatch (no dialog or drop-down open) as `docs/screenshots/delphi-dispatch.png`. Delete the scratch folder.
- [ ] **Step 5: Commit** — "Dispatch an order on the Delphi form".

### Task 4: C# dispatch route, dispatched invoices and owed

**Files:**
- Modify: `csharp/src/WholesaleOrderDesk.Core/Models.cs`, `CreditRules.cs`; `csharp/src/WholesaleOrderDesk.Api/OrderStore.cs`, `OrderEndpoints.cs`, `CreditCheckEndpoints.cs`
- Test: `csharp/tests/WholesaleOrderDesk.Tests/OrderStoreTests.cs`, `OrderApiTests.cs`, the rules tests file

**Interfaces:**
- Produces: `OpenOrders` gains `IReadOnlyList<Invoice> DispatchedInvoices` and `IReadOnlyDictionary<string,int> DispatchedQuantities`, defaulting to empty so existing constructions still compile; `public static Customer WithDispatchedInvoices(Customer c, OpenOrders open)` in `CreditRules`. `StoredOrder` gains `string? DispatchDate` (serialized after `cancelled`) and `string? OrderDate` (`[JsonIgnore]`); `ListedOrder` gains `string? DispatchDate` after `Cancelled`. `OrderTransaction.MarkDispatched(long orderId, string dispatchDate)`; `DispatchResult` enum as Task 2's names; the dispatch logic in one method used by the endpoint inside `InWriteTransaction`.

- [ ] **Step 1: Write the failing tests**: Task 2's rules and store tests in C# names, plus at the route: `DispatchAnswersTheReadBody` (OS-31.2 body text exactly), `DispatchValidationOrder` (415 with `text/plain`; 400 `INVALID_REQUEST` for `[]`, `{"x":1}`, `{"asOfDate":5}`; 400 `INVALID_AS_OF_DATE` for `2026-02-30`; 404 for 7 and `abc`; then 409s in Global Constraints' order with their messages), `TwoDispatchesCannotOvershipStock` (40 and 30 of P001 dispatched in parallel on two `HttpClient`s → one 200, one 409 `NOT_ENOUGH_STOCK`), `CustomersOwedIncludesDispatchedOrders` (C002 `balanceOwedCents` 0, then 21000 after OS-31's dispatch, then 0 after reset), `CustomersTakesNoWriteLock` (as release 10's `ListTakesNoWriteLock`), and the amend/preview/cancel 409 `ORDER_DISPATCHED`.
- [ ] **Step 2: Run** `dotnet test csharp/tests/WholesaleOrderDesk.Tests --filter "FullyQualifiedName~Dispatch|FullyQualifiedName~Owed|FullyQualifiedName~Customers"`. Expected: FAIL.
- [ ] **Step 3: Implement** the table in `EnsureCreated`, the reads, `MarkDispatched`, the route, the per-request customers summary (one read transaction over all customers), and the rules hook. Demo 1's, 4's, 7's and 10's hook lines unchanged.
- [ ] **Step 4: Run** the full suite (all pass), the checker on 5101 (`csharp: 102/102 cases, 39/39 scenarios`), and demos 1, 4, 7 (re-derived set) and 10.
- [ ] **Step 5: Commit** — "Dispatch an order in C#".

### Task 5: Rust dispatch route, dispatched invoices and owed

**Files:**
- Modify: `rust/src/rules.rs`, `rust/src/date.rs`, `rust/src/orders.rs`, `rust/src/api.rs`
- Test: `rust/tests/api.rs`, the unit tests in those files

**Interfaces:**
- Produces: `OpenOrders` gains `pub dispatched_invoices: Vec<Invoice>` and `pub dispatched_quantities: HashMap<String, u32>` (still `Default`); `pub fn with_dispatched_invoices(c: &Customer, open: &OpenOrders) -> Customer`; `impl IsoDate { pub fn add_days(self, days: i64) -> IsoDate }`; `StoredOrder` gains `dispatch_date: Option<String>` (serialized after `cancelled`) and `order_date: Option<String>` (`#[serde(skip)]`); `ListedOrder` gains `dispatch_date`; `DispatchOutcome` enum as Task 2's names.
- Pinned for demo 11: both open-order statements in `OrderTransaction::open_orders` take their dispatched condition from one constant on its own line, exactly `const NOT_DISPATCHED: &str = " AND order_id NOT IN (SELECT order_id FROM dispatched_orders)";`, occurring once in `rust/`; the dispatched-quantities and dispatched-invoices reads do not use it.

- [ ] **Step 1: Write the failing tests**, Task 4's in snake_case (`two_dispatches_cannot_overship_stock` with two concurrent requests on one file; `customers_takes_no_write_lock` with `Instant` and a drop guard), plus `add_days_crosses_month_and_year` with Task 2's dates.
- [ ] **Step 2: Run** `cargo test` in `rust/`. Expected: the new tests fail.
- [ ] **Step 3: Implement** as Task 4. Demo 2's, 5's and 8's hook lines unchanged.
- [ ] **Step 4: Run** `cargo test` (all pass), the checker on 5102 (`rust: 102/102 cases, 39/39 scenarios`), demos 2 (re-derived set), 5 and 8.
- [ ] **Step 5: Commit** — "Dispatch an order in Rust".

### Task 6: Demo 11 (Rust) — a dispatched order still counts as open

**Files:**
- Create: `scripts/demo-dispatched-still-open-bug.ps1`

**Interfaces:**
- Consumes: the pinned line from Task 5 and `spec/demo-dispatched-still-open-expected.json` from Task 1.

- [ ] **Step 1: Write the script** on the pattern of `scripts/demo-own-order-counted-bug.ps1` (port parameter default 5192): copy `rust/` to a scratch folder; require exactly one occurrence of the pinned line and replace it with `const NOT_DISPATCHED: &str = "";`; build and run the copy on 5192 with a scratch db and `--allow-reset`; run the checker; print the OS-31 failures first as the headline; pass only if the failures equal the expectation file exactly; stop the API and remove the scratch folder in `finally`. Header comment states the field and step counts.
- [ ] **Step 2: Run it.** Expected: `Demo passed: exactly the expected N steps failed`; `git status` clean apart from the script; nothing left on 5192.
- [ ] **Step 3: Commit** — "Add demo 11: a dispatched order still counts as open".

### Task 7: Browser page — Dispatch order

**Files:**
- Modify: `web/index.html`, `web/app.js`, `web/styles.css` if needed
- Create: `docs/screenshots/web-dispatch.jpg`

**Interfaces:**
- Produces: `savedOrderText(order)` gives `dispatched` for an order with `dispatchDate`, matching Task 3's output.

- [ ] **Step 1: Check the helper in Node first** with Task 3's case. Expected: FAIL.
- [ ] **Step 2: Implement** the `Dispatch order` button with Global Constraints' behaviour (`confirm()` prompt; POST with the page's as-of date; `holdBusy` while in flight; refill lines from the body; refetch `/api/customers` and the saved orders after a dispatch and after a reset).
- [ ] **Step 3: Check in a headless browser** (Edge; no installs) against C# 5101 and Rust 5102 with scratch databases: OS-31's save, load, Dispatch, accept → `Order 1 dispatched.`, Owed `$210.00`, list `dispatched`; reload of order 1 → `Order 1 is dispatched.`; declining the prompt sends nothing; OS-36's 61 → the `NOT_ENOUGH_STOCK` message and the order stays loaded. Save the C# capture (no dialog open) as `docs/screenshots/web-dispatch.jpg`.
- [ ] **Step 4: Commit** — "Dispatch an order on the browser page".

### Task 8: check-all, README, measured run

**Files:**
- Modify: `scripts/check-all.ps1`, `README.md`

- [ ] **Step 1: `check-all.ps1`.** Add 5192 to the free-port checks; run `demo-dispatched-still-open-bug.ps1` after demo 10; add CLI steps `--dispatch without --db exits 1` (`--data … --products … --dispatch 1`) and `--dispatch with --line exits 1` (`--db <scratch> --dispatch 1 --line P001 1`), scratch db cleaned in `finally`; update the header comment.
- [ ] **Step 2: README.** A release 11 section (the invoice rule and 30-day terms, stock on hand, the route, its validation and messages, `GET /api/customers`' owed, `--dispatch` and exit 4, the screens, OS-31..OS-39, demos 2 and 7 re-derived, demo 11), the opening paragraph's scenario count (39 as of release 11), "Later releases" (partial dispatch, receiving stock), the two screenshots with accurate captions, the demo 11 entry (Rust, port 5192, its counts), and a truthful "Not proven for release 11" paragraph (Delphi and demos on this machine only; screens driven by script; hand checks Dmitry's; hosted CI not yet run).
- [ ] **Step 3: Run** `pwsh -NoProfile -File scripts/check-all.ps1` (about 10 minutes). Expected: exit 0; `delphi`, `csharp` and `rust` each `102/102 cases, 39/39 scenarios`; all eleven demos `Demo passed`. Record the measured results as release 10's are.
- [ ] **Step 4: Commit** — "Run demo 11 in check-all and document release 11".
