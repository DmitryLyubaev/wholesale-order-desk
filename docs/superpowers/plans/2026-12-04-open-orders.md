# Release 8: Open Orders and Cancelling Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make saved orders count: a customer's open orders use up that customer's available credit, and everyone's open orders hold back the stock they ordered, in every check (plain, save, amend; an amendment leaves its own order out). Let the clerk cancel a saved order, which then stops counting. Delphi, C# and Rust do this identically; 22 shared order scenarios prove parity; an eighth failure demo (Rust) is added.

**Architecture:**
- **Shared files first.** `spec/order-scenarios.json` gains a dated amendment to OS-01..OS-12 and the new OS-13..OS-22, with two new step kinds (`check`, `cancel`). Demo 7's expectation is re-derived and demo 8's written. The checker resets each API before the cases too, maps Delphi exit 4 to 409, and runs the new steps. The self-test and fake command line move with them.
- **Each language, in turn,** gives its rules an "open orders" input (this customer's open total, and open quantities per product). With none, every result is exactly as before. The catalogue is netted before release 4's allocation runs, so every demo hook line is untouched. The order store gains `cancelled_orders`, reads open orders, and cancels. Save and amend read open orders, check and write inside one `BEGIN IMMEDIATE` transaction.
- **Each shell then exposes it:**
  - The Delphi command line gets `--cancel`, plain checks with `--db`, and exit 4.
  - Both APIs get the cancellation endpoint, `409` and `415`.
  - Both screens get Cancel order, keep an order loaded after Save and Save amendment, and load cancelled orders read-only.

**Tech Stack:**
- Delphi: 10.2 `dcc32` via `scripts/build-delphi.ps1`, FireDAC static SQLite 3.9.2. No inline `var`.
- C#: .NET 10, xUnit, `Microsoft.Data.Sqlite` (already referenced).
- Rust: stable, always `--locked`, `rusqlite` `=0.37.0` (already locked). No new dependencies anywhere.
- Browser page: plain HTML/JS. Scripts: PowerShell 7.

**Spec:** `docs/superpowers/specs/2026-12-04-open-orders-design.md` (commit `edfdeb5`). It builds on the release 1–7 designs in the same folder. Its rules, texts, scenario table and amendments are authoritative: copy their values exactly.

## Global Constraints

- **Unchanged from releases 1–7:**
  - Everything not amended by the spec still holds.
  - The 102 cases and their expected answers.
  - The credit-check body's 20 fields.
  - Demos 1–6 and their expectation files.
  - `GET /api/products` and `GET /api/customers`.
- **Files are LF-only with no BOM,** except `csharp/WholesaleOrderDesk.sln` and the two existing CRLF/BOM project files, whose endings stay as they are. Before every commit, `git diff --stat` must equal `git diff --stat --ignore-cr-at-eol`.
- **New table,** created on open in all three stacks beside the release 7 ones: `CREATE TABLE IF NOT EXISTS cancelled_orders (order_id INTEGER PRIMARY KEY REFERENCES orders(order_id))`.
  - An open order is an `orders` row whose id is not in `cancelled_orders`.
  - Numbering is unchanged: `MAX(order_id)` over `orders`, cancelled rows included.
  - Reset deletes all three tables, `cancelled_orders` first.
  - SQL stays within SQLite 3.9.
- **Open orders** for a check of customer `C`, leaving out order `n` when amending `n` (no exclusion otherwise):
  - `CreditCents` = the sum of `order_total_cents` of `C`'s open orders.
  - `Quantities` = per `product_id`, the sum of `quantity` over every customer's open orders' lines.
  - The rules then:
    - compute available credit as limit − owed − `CreditCents`;
    - give allocation and shortages a catalogue whose `availableQuantity` is max(0, catalogue − open quantity);
    - leave everything else unchanged.
  - Typed-total checks use `CreditCents` only.
  - With no open orders (`CreditCents` 0, no quantities), every result is byte-identical to release 7.
- **Texts:**
  - Every place a text writes "available credit of {X}" writes "available credit of {X} ({Y} on open orders)" when `CreditCents` Y > 0. That covers approve, the partial approve, order exceeds, shipment exceeds and "It also exceeds".
  - Each shortage entry "{p} ({o} ordered, {a} available)" becomes "{p} ({o} ordered, {a} available, {z} on open orders)" when product p's open quantity z > 0. Here `{a}` is the netted figure.
  - Amounts use the existing money formatter, including negatives.
- **Atomic writes:** save and amend open one `BEGIN IMMEDIATE` transaction, using release 7's per-stack settings. Inside it they:
  1. re-load the order (amend: still present and not cancelled);
  2. read open orders;
  3. run the check;
  4. write if approved;
  5. commit.

  A held result writes nothing. Cancel is one transaction: check present, check not cancelled, insert.
- **Read body,** field order exact: `{"orderId": n, "customerId": "…", "orderTotalCents": n, "cancelled": false, "lines": [{"productId": "…", "quantity": n}]}`.
- **Cancel:** `POST /api/orders/{orderId}/cancellation`, validated in this order:
  1. content type;
  2. body must be a JSON object with no fields, else `400 INVALID_REQUEST`;
  3. order id (release 7 rule; invalid or not stored is `404 ORDER_NOT_FOUND`);
  4. already cancelled: `409 ORDER_CANCELLED`.

  Success is `200` with the read body, `cancelled` true.
- **Amend** of a cancelled order: after release 7's validation (shape, lines, date, 404), `409 ORDER_CANCELLED`; nothing changes.
- **Content type:** save, amend and cancel require a `Content-Type` whose media type is `application/json`, case-insensitively, with parameters such as `charset` allowed. Anything else, or none, is `415 UNSUPPORTED_MEDIA_TYPE`, checked before anything else, including the order id. `POST /api/credit-checks` and reset are unchanged.
- **Messages,** identical in C#, Rust and the Delphi command line (the checker does not compare them):
  - `ORDER_CANCELLED`: `That order is cancelled.`
  - `UNSUPPORTED_MEDIA_TYPE`: `Content-Type must be application/json.`
  - Cancel `INVALID_REQUEST`: `Body must be an empty JSON object.`
- **Delphi command line:**
  - New form: `CreditCheckCli.exe --data <p> --products <p> --db <p> --cancel <orderId>`. Its exit-1 rules match `--order`'s, and without `--db` it exits 1.
  - A plain check (typed or lines, with or without `--original-line`) opens `--db` when given and counts its open orders. Without `--db` it counts none.
  - Exit 4 is `ORDER_CANCELLED`, from `--cancel` or `--amend`. Exits 0–3 are unchanged.
  - Output is the API body.
- **Pinned demo 8 line,** in `rust/src/orders.rs`, occurring exactly once in the Rust sources, used for the amendment exclusion: `let excluded = exclude_order_id.unwrap_or(0);` (order ids are above 0, so 0 excludes nothing). The demo replaces it with `let excluded = exclude_order_id.map_or(0, |_| 0);`.
- **Demo hook lines,** each still exactly once and untouched:
  - C# demo 1: `p.Status == PaymentStatus.Cleared`.
  - Rust demo 2: `open.sort_by(...)` in `rust/src/overdue.rs`.
  - Delphi demo 3: `if Quantity >= Breaks[I].MinQuantity then`.
  - C# demo 4: `var allocated = Math.Min(line.Quantity, left[line.ProductId]);`.
  - Rust demo 5: `let credit_cents = if partial { ship_total_cents } else { order_total_cents };`.
  - Delphi demo 6: `Reduces := QuantitiesReduce and (Result.OrderTotalCents <= Result.OriginalTotalCents);`.
  - C# demo 7: `var saved = result.Decision == "approve";`.
- **Ports:** C# 5101, Rust 5102, demos 5199 (1), 5198 (2), 5197 (4), 5196 (5), 5195 (7), 5194 (8).
- **Database files:** tests, the checker, every demo and `check-all.ps1` use scratch files and never touch `data/*.db`.
- **Delphi form driving:** a driver may send only these messages, and only to its own process:
  - WM_SETTEXT, WM_GETTEXT, BM_CLICK and CB_SETCURSEL;
  - WM_COMMAND/CBN_SELCHANGE, with the control ID masked to 16 bits;
  - WM_CLOSE.

  It must never send LVM_*, CB_GETLBTEXT or any message carrying a pointer. Read list contents from screenshots.
- **Git:**
  - Identity `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>` (set), on branch `release-8-open-orders` (exists).
  - Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Nothing is pushed.
  - After Task 1 the new scenarios fail against each language until its own task. Unit tests and the self-test pass at every commit.

### Scenario file additions

```json
{ "action": "check", "request": { "customerId": "C002", "orderTotal": "2800.00", "asOfDate": "2026-12-01" },
  "expect": { "status": 200, "body": { "...": "all 20 fields" } } },
{ "action": "cancel", "orderId": 1,
  "expect": { "status": 200, "body": { "orderId": 1, "customerId": "C002", "orderTotalCents": 42000, "cancelled": true, "lines": [ { "productId": "P001", "quantity": 40 } ] } } },
{ "action": "cancel", "orderId": 1, "expect": { "status": 409, "errorCode": "ORDER_CANCELLED" } }
```

A `check` request is a credit-check request (typed or lines; key order as in `spec/credit-check-cases.json`). The file's top level gains `"amendments": [{ "date": "2026-12-04", "note": "…" }]` describing the OS-01..OS-12 changes. Use the shape of the cases file's `amendments` entry if it differs.

## Review Focus

1. **Content type forms:**
   - These must be `415`, with nothing changed: no `Content-Type`, `text/plain`, `application/x-www-form-urlencoded`, `multipart/form-data`, and `application/jsonx`.
   - These must be accepted: `application/json`, `Application/JSON`, and `application/json; charset=utf-8`.
   - `415` comes before `404` for a bad order id.
   - Pinned by API tests in Tasks 5 and 7.
2. **Concurrent saves:** two stores on one file, two threads, each saving C002 P003 "100" ($1,999.00) at the same time. Exactly one is approved, and the other is held with "($1,999.00 on open orders)". Pinned by store tests in Tasks 2, 5 and 7.
3. **A release 7 database file:**
   - Opening a file that has `orders` and `order_lines` but no `cancelled_orders` adds the table and keeps the orders. They read back with `cancelled` false and count as open.
   - Pinned by store tests in Tasks 2, 5 and 7: create the two release 7 tables by hand, then open.
4. **A cancelled order's stock and credit no longer count, but other open orders still do,** including another customer's for stock. Pinned by OS-16 and OS-19 plus a mixed unit test in Tasks 2, 5 and 7: C004 P001 40 open; C002 P001 10 cancelled; a C002 check of P001 21 shows "20 available, 40 on open orders".
5. **Screens after cancel and reload:**
   - Cancel order is enabled only while a saved order is loaded.
   - After cancelling, the amendment ends and the lines stay.
   - Loading a cancelled order fills the lines, shows `Order {n} is cancelled.`, and Save order then saves a new order.
   - Cancelling from another window then amending shows `Order {n} is cancelled.`
   - Pinned in Tasks 4 and 9.

---

### Task 1: Scenarios, demo 7 and 8 expectations, checker, fake CLI, self-test

**Files:**
- Modify: `spec/order-scenarios.json`, `spec/demo-held-order-saved-expected.json`, `scripts/check.ps1`, `scripts/tests/fake-cli.ps1`, `scripts/tests/test-check.ps1`.
- Create: `spec/demo-own-order-counted-expected.json`.

**Interfaces:**
- Produces:
  - The 22 scenarios.
  - The two step kinds (`check`, `cancel`).
  - A checker summary such as `<target>: 102/102 cases, 22/22 scenarios`.
  - Exit 4 mapped to `409`.
  - An API reset before the cases.

- [ ] **Step 1: Amend OS-01..OS-12** per the spec's "Amendments" section: every read body gains `cancelled` false after `orderTotalCents`; OS-03.2, OS-12.2 and OS-12.3 are recomputed with order 1 open. Add the `amendments` entry.
- [ ] **Step 2: Add OS-13..OS-22** from the spec's table, every step's full expected body or error code. Compute bodies by the release 3–7 rules plus the open-order rules in Global Constraints.
- [ ] **Step 3: Validate** with a throwaway scratchpad script (not committed) that recomputes every field of every step from the rules and data files, rather than copying the spec's figures. Expected: no differences from the file, and every figure the spec's table states, including OS-12.2's `shortfallCents` 1101000.
- [ ] **Step 4: Derive both demo expectations** with the same script, by simulating each bug over all 22 scenarios. For demo 7, held saves and amendments are stored, so they count in later steps. For demo 8, an amendment's own order is not left out.
  - Write `spec/demo-held-order-saved-expected.json` with its dated amendment.
  - Write `spec/demo-own-order-counted-expected.json`, target `rust`, in the same shape as the other demo files.
  - Both must include every failing field of every step, in step order. Check them against the spec's named examples:
    - demo 7: OS-12.3 held, and OS-19.4 numbered 3 with `($220.50 on open orders)`;
    - demo 8: OS-17.2 held with `58 ordered, 5 available, 55 on open orders`, and OS-18.2 held for credit.
- [ ] **Step 5: `scripts/check.ps1`.**
  - Reset each API before its cases. A reset failure fails the target, with the existing message.
  - Run `check` steps through the cases' request path (API) or argument builder (Delphi, with the scenario's `--db`).
  - Run `cancel` steps as `POST /api/orders/{id}/cancellation`, body `{}` and `application/json` (API), or `--cancel <id>` (Delphi).
  - Map Delphi exit 4 to `409`.
  - Update the header comment.
- [ ] **Step 6: `scripts/tests/fake-cli.ps1`.**
  - Treat `--cancel` and any plain check given `--db` as scenario calls. A plain check without `--db` still answers cases.
  - Map an expected `409` to exit 4.
  - Update the header comment.
- [ ] **Step 7: `scripts/tests/test-check.ps1`.**
  - The clean run reads `delphi: 102/102 cases, 22/22 scenarios`.
  - Type guard:
    - read and cancel bodies have exactly 5 fields, in order;
    - `check` bodies have the 20 fields;
    - each `cancel` step expects 200, 404 or 409.
  - Add one mutation run, the existing kind, on OS-20: `FAKE_STEP_ERROR=OS-20.3` gives exactly the failures `status` and `error.code` for `OS-20.3`, and `0/1 scenarios`.
- [ ] **Step 8: Run** `pwsh scripts/tests/test-check.ps1` → `check.ps1 self-test passed`.
- [ ] **Step 9: Commit** `spec scripts` with the message "Add the open-order scenarios and cancellation steps to the checker".

---

### Task 2: Delphi rules, store and layer count open orders and cancel (unit tests)

**Files:**
- Modify: `delphi/src/CreditRules.pas`, `delphi/src/OrderStore.pas`, `delphi/src/SavedOrders.pas`, `delphi/src/CreditCheckJson.pas`, `delphi/tests/SavedOrderTests.pas`.
- Create: `delphi/tests/OpenOrderTests.pas` (added to `delphi/tests/CreditRulesTests.dpr`).

**Interfaces:**
- Produces, in `CreditRules`:
  - `TOpenQuantity = record ProductId: string; Quantity: Integer; end;`
  - `TOpenOrders = record CreditCents: Int64; Quantities: TArray<TOpenQuantity>; end;`
  - `function NoOpenOrders: TOpenOrders;`
  - Overloads of `CheckCredit`, `CheckPricedOrder` and `CheckAmendedOrder`, each taking `const Open: TOpenOrders` as the last parameter, after `AllowPartial` where present. The existing signatures stay and delegate with `NoOpenOrders`.
- Produces, in `OrderStore`:
  - `TStoredOrder` gains `Cancelled: Boolean`.
  - `TCancelResult = (crCancelled, crNotFound, crAlreadyCancelled);`
  - `function TOrderStore.OpenOrders(const CustomerId: string; ExcludeOrderId: Int64): TOpenOrders;` (`0` excludes nothing).
  - `function TOrderStore.CancelOrder(OrderId: Int64; out Order: TStoredOrder): TCancelResult;`
  - Any transaction helper the layer needs.
- Produces, in `SavedOrders`:
  - `SaveCheckedOrder` and `AmendSavedOrder` keep their signatures and now run atomically per Global Constraints.
  - `AmendSavedOrder` raises `EStoredOrderCancelled = class(Exception)` when the order is cancelled inside its transaction.
  - `function OpenOrdersFor(Store: TOrderStore; const CustomerId: string): TOpenOrders;` (`Store` nil → `NoOpenOrders`).
- Produces, in `CreditCheckJson`: `StoredOrderToJson` writes `cancelled`.

- [ ] **Step 1: Write the failing tests** in `OpenOrderTests.pas`:
  - Rules, with real data as of 2026-12-01:
    - With `NoOpenOrders`, CC-01 and CC-79 give results equal to the old overloads.
    - C002 typed 280000 with `CreditCents` 21000 gives OS-13's text and shortfall 1000.
    - C002 P001 "21" with P001 open 40 gives OS-15.2's allocation and text.
    - C002 P001 "1" with P001 open 61 gives available 0 and OS-22.2's text.
    - A negative available credit is written by `FormatMoney`.
  - In `SavedOrderTests.pas`:
    - store: `OpenOrders` sums the customer's totals only, sums every customer's quantities, leaves out the excluded order, and leaves out cancelled orders (Review Focus 4's mixed case);
    - store: `CancelOrder` gives `crCancelled`, then `crAlreadyCancelled`; a missing order gives `crNotFound`; a cancelled order loads with `Cancelled` True; numbering after cancelling the newest order continues (OS-21);
    - store: a release 7 file is upgraded (Review Focus 3);
    - layer: OS-14 (second save held), OS-17 and OS-18 (an amendment leaves itself out), amending a cancelled order raises `EStoredOrderCancelled`;
    - concurrency: two stores, two threads (Review Focus 2);
    - JSON: `StoredOrderToJson` of OS-19's cancelled order equals `{"orderId":1,"customerId":"C002","orderTotalCents":42000,"cancelled":true,"lines":[{"productId":"P001","quantity":40}]}`.
- [ ] **Step 2: Build and see them fail.** `pwsh scripts/build-delphi.ps1 -Project tests` → compile errors.
- [ ] **Step 3: Implement.**
  - The netting happens in `CheckPricedOrder`, building the netted `TArray<TProduct>` that `AllocateStock` and `StockShortages` receive. `StockRules.pas` is unchanged.
  - The open-quantity note is added where the shortage text is built.
  - One helper writes "available credit of …" for every sentence.
- [ ] **Step 4: Run.** `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe` → all pass (205 existing, unchanged, plus the new ones).
- [ ] **Step 5: Commit** with the message "Count open orders and cancel orders in the Delphi units".

---

### Task 3: Delphi command line: cancel, plain checks with --db, exit 4 (22/22; demos 3 and 6)

**Files:**
- Modify: `delphi/CreditCheckCli.dpr`.

**Interfaces:**
- Consumes: Task 2's units.

- [ ] **Step 1: Parse** `--cancel <orderId>`, which needs `--db` and is otherwise like `--order`. A plain check opens `--db` when given. Update the header comment and `Usage`.
- [ ] **Step 2: Run each form.**
  - Cancel answers:
    - not found: exit 3;
    - already cancelled: exit 4, `ORDER_CANCELLED`;
    - success: the read body.
  - Amend first loads the order: a cancelled one is exit 4. `EStoredOrderCancelled` from the layer is also exit 4.
  - A plain check passes `OpenOrdersFor` to the new overloads.
- [ ] **Step 3: Check by hand** (scratch `--db`):
  - `--cancel 1` without `--db` → exit 1;
  - `--cancel abc` → exit 3;
  - `--as-of 2026-12-01 --cancel 1` → exit 1.
- [ ] **Step 4: Shared run.** `pwsh scripts/build-delphi.ps1; pwsh scripts/check.ps1 -Target delphi` → `delphi: 102/102 cases, 22/22 scenarios`. No `data/*.db` appears.
- [ ] **Step 5: Demos.** `pwsh scripts/demo-break-off-by-one-bug.ps1` and `pwsh scripts/demo-quantities-only-reduction-bug.ps1` → each passes with its unchanged set.
- [ ] **Step 6: Commit** with the message "Cancel orders and count open orders on the Delphi command line".

---

### Task 4: Delphi form: Cancel order, stays loaded after save, cancelled orders

**Files:**
- Modify: `delphi/src/MainForm.pas`, `delphi/src/MainForm.dfm`.

**Interfaces:**
- Consumes: Task 2's units.

- [ ] **Step 1: Checks count open orders.** Check passes `OpenOrdersFor(FStore, …)` to the new overloads, and so does a release 6 Start amendment check.
- [ ] **Step 2: Controls and rules** (spec "Screens"):
  - `btnCancelOrder: TButton` (`Cancel order`) beside Load order. It is enabled while `FLoadedOrderId > 0`. Clicking it gives `Order {n} cancelled.` and ends the amendment; the lines stay.
  - After a saved order or a saved amendment, the order is loaded: `FLoadedOrderId`, `FOriginalLines` = the saved lines, and `Amending order {n} ({N} lines)`.
  - Loading a cancelled order fills the customer and lines, starts no amendment, and shows `Order {n} is cancelled.`
  - An `EStoredOrderCancelled`, or a cancel that answers already-cancelled, shows `Order {n} is cancelled.` and ends the amendment.
- [ ] **Step 3: Build and drive the form,** under the driver rule, against a scratch copy of the data folder:
  1. C002, P001 × 40, Save order → `Saved as order 1.`, `Amending order 1 (1 line)`.
  2. Click Save amendment again → `Order 1 amended.`, still loaded.
  3. Cancel order → `Order 1 cancelled.`
  4. Load order 1 → `Order 1 is cancelled.` with P001 40 shown and no amendment.
  5. Save order → `Saved as order 2.`
  6. Then, in a second window, cancel order 2, and in the first window Save amendment → `Order 2 is cancelled.`

  Save `docs/screenshots/delphi-open-orders.png` showing a held result with "on open orders" text.
- [ ] **Step 4: Commit** with the message "Cancel orders in the Delphi form and keep saved orders loaded".

---

### Task 5: C# rules, store and endpoints (unit and API tests)

**Files:**
- Modify:
  - `csharp/src/WholesaleOrderDesk.Core/CreditRules.cs`, `Models.cs`.
  - `csharp/src/WholesaleOrderDesk.Api/OrderStore.cs`, `OrderEndpoints.cs`, `CreditCheckEndpoints.cs`.
  - `csharp/tests/WholesaleOrderDesk.Tests/OrderStoreTests.cs`, `OrderApiTests.cs`.
- Create: `csharp/tests/WholesaleOrderDesk.Tests/OpenOrderRulesTests.cs`.

**Interfaces:**
- Produces, in `Models.cs`: `public sealed record OpenOrders(long CreditCents, IReadOnlyDictionary<string, int> Quantities) { public static OpenOrders None { get; } }`.
- `CreditRules.Check`, `CheckPricedOrder` and `CheckAmendedOrder` gain a last parameter `OpenOrders? open = null`, where null means `None`. `StockRules.cs` is unchanged.
- Produces, in `OrderStore`:
  - `StoredOrder` gains `bool Cancelled`, after `OrderTotalCents`.
  - `OpenOrders ReadOpenOrders(string customerId, long? excludeOrderId)`.
  - `CancelResult Cancel(long orderId, out StoredOrder? order)`, with `enum CancelResult { Cancelled, NotFound, AlreadyCancelled }`.
  - A write-transaction method that save and amend use, so they meet Global Constraints.

- [ ] **Step 1: Write the failing tests:**
  - the rules tests of Task 2 Step 1;
  - the store tests of Task 2 Step 1, including Review Focus 2, 3 and 4;
  - API tests in `OrderApiTests`:
    - OS-13, OS-19 and OS-20 end to end;
    - `POST /api/credit-checks` counts open orders;
    - the Review Focus 1 table on save, amend and cancel;
    - cancel with `{"x":1}`, `[]` or no body → `400`;
    - cancel `abc` → `404`;
    - a cancel answering 200 has a raw body starting `{"orderId":1,"customerId":"C002","orderTotalCents":`.
- [ ] **Step 2: Run and see them fail.** `dotnet test csharp`.
- [ ] **Step 3: Implement.**
  - Netting happens in `CheckPricedOrder`, before `StockRules.Allocate`.
  - Map `POST /api/orders/{id}/cancellation`.
  - The content-type guard runs first on the three write routes.
  - The pinned demo 7 line stays the single save decision.
  - Do not touch `StockRules.cs` or the demo 1 line.
- [ ] **Step 4: Run.** `dotnet test csharp` → all pass (319 existing plus the new ones). No `data/*.db` appears.
- [ ] **Step 5: Commit** with the message "Count open orders and cancel orders in the C# API".

---

### Task 6: C# parity 102/102 and 22/22; demos 1, 4 and 7

**Files:** none expected. If a demo script needs a change, explain why in the commit.

- [ ] **Step 1: Parity.** Start the API on 5101 as `check-all.ps1` does, with a scratch `--db` and `--allow-reset`. Run `pwsh scripts/check.ps1 -Target csharp -CSharpUrl http://localhost:5101` → `csharp: 102/102 cases, 22/22 scenarios`. Stop only the process you started.
- [ ] **Step 2: Demos.**
  - `pwsh scripts/demo-pending-bug.ps1` → `exactly the expected 13 cases failed`.
  - `pwsh scripts/demo-full-stock-per-line-bug.ps1` → `exactly the expected 4 cases failed`.
  - `pwsh scripts/demo-held-order-saved-bug.ps1` → `Demo passed: exactly the expected <N> steps failed`, where N is the number of distinct `case` values in its re-derived file.
- [ ] **Step 3: Commit** only if anything changed. Otherwise record the three outputs in the task report.

---

### Task 7: Rust rules, store and endpoints; parity; demos 2 and 5

**Files:**
- Modify: `rust/src/rules.rs`, `rust/src/orders.rs`, `rust/src/api.rs`, `rust/src/lib.rs`, `rust/tests/api.rs`.

**Interfaces:**
- Produces:
  - `#[derive(Debug, Clone, Default, PartialEq)] pub struct OpenOrders { pub credit_cents: i64, pub quantities: HashMap<String, u32> }` in `rules.rs`.
  - `check_credit`, `check_priced_order` and `check_amended_order` gain a last parameter `open: &OpenOrders`. Existing callers pass `&OpenOrders::default()`, and `stock.rs` is unchanged.
- Produces, in `orders.rs`:
  - `StoredOrder` gains `pub cancelled: bool`, after `order_total_cents`.
  - `pub fn open_orders(&self, customer_id: &str, exclude_order_id: Option<i64>) -> rusqlite::Result<OpenOrders>`, containing the pinned demo 8 line.
  - `pub enum CancelOutcome { Cancelled(StoredOrder), NotFound, AlreadyCancelled }` and `pub fn cancel(&self, order_id: i64) -> rusqlite::Result<CancelOutcome>`.
  - A method that runs read, check and write in one immediate transaction for save and amend.
- Route: `POST /api/orders/{order_id}/cancellation`.

- [ ] **Step 1: Write the failing tests:** the rules and store tests of Task 2 Step 1 in the crate's test modules, and the API list of Task 5 Step 1 in `rust/tests/api.rs`.
- [ ] **Step 2: Run and see them fail,** then implement. Do not touch `overdue.rs`, `stock.rs` or the demo 5 line.
- [ ] **Step 3: Run.** `cargo test --manifest-path rust/Cargo.toml --locked` → all pass (75 + 49 existing plus the new ones).
- [ ] **Step 4: Parity and demos.**
  - Start the API on 5102 with a scratch `--db` and `--allow-reset`.
  - `pwsh scripts/check.ps1 -Target rust -RustUrl http://localhost:5102` → `rust: 102/102 cases, 22/22 scenarios`.
  - `pwsh scripts/demo-newest-first-bug.ps1` → `exactly the expected 5 cases failed`.
  - `pwsh scripts/demo-whole-order-credit-bug.ps1` → `exactly the expected 3 cases failed`.
- [ ] **Step 5: Commit** with the message "Count open orders and cancel orders in the Rust API".

---

### Task 8: Demo 8, an order counted against its own amendment (Rust)

**Files:**
- Create: `scripts/demo-own-order-counted-bug.ps1`.

**Interfaces:**
- Consumes: the pinned line (Task 7) and `spec/demo-own-order-counted-expected.json` (Task 1).

- [ ] **Step 1: Write the script, copying the shape of `scripts/demo-newest-first-bug.ps1`** (Rust copy and build) and the scenario-step reporting of `scripts/demo-held-order-saved-bug.ps1`.
  - Port 5194.
  - Replace the pinned line in the copy's `src/orders.rs` with the bug line, stopping unless the original occurs exactly once.
  - Start with `--db <scratch>/orders.db --allow-reset`.
  - Print the `OS-17.` lines first, as the headline.
  - Report `Demo passed: exactly the expected <N> steps failed`.
- [ ] **Step 2: Run it.** `pwsh scripts/demo-own-order-counted-bug.ps1` → `rust: 102/102 cases, <k>/22 scenarios` and the pass line. `git status` shows no change under `rust/`.
- [ ] **Step 3: Commit** with the message "Add demo 8: an order counted against its own amendment".

---

### Task 9: Browser page: Cancel order, stays loaded after save, cancelled orders

**Files:**
- Modify: `web/index.html`, `web/app.js`, `web/styles.css`.

- [ ] **Step 1: Controls and rules** as in Task 4 Step 2:
  - `#cancel-order` posts `{}` with `Content-Type: application/json` to `/api/orders/{n}/cancellation`.
  - A `409 ORDER_CANCELLED` from amend or cancel shows `Order {n} is cancelled.`
  - Load reads `cancelled` from the body.
  - Export any new message helper beside `savedMessage` for the Node check.
- [ ] **Step 2: Layout.** Desktop: nothing wraps awkwardly. At 375px: no sideways scroll.
- [ ] **Step 3: Browser check against both backends,** each started with a scratch `--db`: the Task 4 Step 3 walk-through, using a second browser tab as the second window. Save the C# held result as `docs/screenshots/web-open-orders.jpg`.
- [ ] **Step 4: Commit** with the message "Cancel orders in the browser page and keep saved orders loaded".

---

### Task 10: check-all, CI, README

**Files:**
- Modify: `scripts/check-all.ps1`, `README.md`, and `.github/workflows/ci.yml` only if a step needs it.

- [ ] **Step 1: `check-all.ps1`:**
  - add a `'Delphi CLI rejects --cancel without --db'` step (exit 1);
  - add `$Demo8Port = 5194` to the port checks;
  - run demo 8 after demo 7 (`'Demo 8: an order counted against its own amendment (Rust)'`);
  - make the header comment list all eight demos.
- [ ] **Step 2: Run everything.** Note whether any `data/*.db` exists, run `pwsh scripts/check-all.ps1`, and check that none appeared.
  - Expected: exit 0; `102/102 cases, 22/22 scenarios` for Delphi, C# and Rust; all eight demos pass; the self-test and the three unit suites pass.
  - Record the exact counts and the elapsed time.
- [ ] **Step 3: README,** a release 8 section in the style of release 7's:
  - scope and why;
  - the open-order rules and texts;
  - cancel and its errors;
  - content type;
  - the screens;
  - the scenarios;
  - demo 8 beside demos 1–7;
  - both screenshots;
  - measured results dated 4 December 2026 from Step 2, with release 7's labelled as history.

  Also correct the stale "hosted CI has not been run" lines for releases 6 and 7: both ran on their PRs and merges and passed. "Later releases" loses "open orders count against credit and stock".
- [ ] **Step 4: Commit** with the message "Run demo 8 in check-all and document release 8".
