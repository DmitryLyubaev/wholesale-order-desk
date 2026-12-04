# Release 7: Saved Orders Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the clerk save an approved order, read it back by number, and amend it; an amendment is checked by the release 6 rules against the stored lines and saved only when approved. Delphi, C# and Rust do this identically over one SQLite file each; 12 shared order scenarios prove parity; a seventh failure demo (C#) is added.

**Architecture:**
- **Shared files first.** `spec/order-scenarios.json` (12 scenarios, every step's full expected answer), demo 7's expectation file, and a scenario runner in `check.ps1` (fresh database file per scenario for the Delphi command line, `POST /api/test/reset` per scenario for the APIs). The self-test and the fake command line move with them.
- **Each language, in turn,** adds an order store (SQLite, the same schema) and a thin "save if approved" layer over its existing checks: saving runs the existing priced check; amending prices the stored lines as the original and runs the existing amended check. No rule code changes, so every demo hook line still occurs once.
- **Each shell then exposes it:** the Delphi command line gets `--db`, `--save`, `--amend`, `--order`; both APIs get the three order endpoints, the reset endpoint, `--db` and `--allow-reset`; both screens get Save order / Save amendment, an order number field and Load order.

**Tech Stack:**
- Delphi: 10.2 `dcc32` via `scripts/build-delphi.ps1`, FireDAC with its static SQLite (3.9.2). No inline `var`.
- C#: .NET 10, xUnit, `Microsoft.Data.Sqlite` 10.0.9 (in the local NuGet cache).
- Rust: stable, always `--locked` once the lock is updated in Task 8; `rusqlite` `=0.37.0`.
- Browser page: plain HTML/JS. Scripts: PowerShell 7.

**Spec:** `docs/superpowers/specs/2026-12-04-saved-orders-design.md` (commit `8381883`). It builds on the release 1–6 designs in the same folder. Its rules, scenario table and demo table are authoritative: copy their values exactly.

## Global Constraints

- **Everything from releases 1–6 still holds,** unchanged: `POST /api/credit-checks` and its 20-field body, the 102 cases, all six demos and their expectation files.
- **Files are LF-only with no BOM,** except `csharp/WholesaleOrderDesk.sln` and the two existing CRLF/BOM project files, whose endings stay as they are. Edit with an editor tool. Before every commit, `git diff --stat` must equal `git diff --stat --ignore-cr-at-eol`.
- **Schema,** created with `CREATE TABLE IF NOT EXISTS` on open, identical in all three stacks:
  - `orders (order_id INTEGER PRIMARY KEY, customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL)`
  - `order_lines (order_id INTEGER NOT NULL REFERENCES orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no))`
- **SQL stays within SQLite 3.9** (Delphi's static build): no `RETURNING`, no upsert, no window functions.
- **Numbering:** a save computes `SELECT COALESCE(MAX(order_id), 0) + 1 FROM orders` inside its write transaction and inserts that id explicitly. Save (order + lines) and amend (delete lines, insert lines, update total) are each one transaction. `line_no` is 1-based in request order. Reset deletes every row of both tables.
- **What is stored:** the customer id; `orderTotalCents` of the check result; one row per request line, in order, taking `productId` and the integer `quantity` from the result's priced lines (split lines stay split).
- **Saved only on approve.** Save: approve → stored, `201 {"orderId": n, "saved": true, "result": <20 fields>}`; hold → nothing stored, `200 {"orderId": null, "saved": false, "result": …}`. Amend: approve → lines and total replaced, `200 {"orderId": n, "saved": true, "result": …}`; hold → nothing changes, `200 {"orderId": n, "saved": false, "result": …}`. Field order exactly as written.
- **Read body:** `{"orderId": n, "customerId": "…", "orderTotalCents": n, "lines": [{"productId": "…", "quantity": n}]}`, lines in `line_no` order.
- **Order number text:** 1 to 9 ASCII digits `0`–`9` with a value above 0 (`001` is order 1). Anything else (empty, `0`, 10 digits, sign, space, non-ASCII digit, letters) and any number not stored is `404 ORDER_NOT_FOUND`.
- **Validation order:**
  - Save: the credit check's (shape, lines priced, date, customer), same codes. Shape fails also when `lines` is missing or when `orderTotal` or `originalLines` is present.
  - Amend: shape (`lines` required; `customerId`, `orderTotal` or `originalLines` present is invalid), lines priced, date, then the order (404). The stored customer is used; `asOfDate` and `allowPartial` come from the amendment request. The stored lines are priced with the existing pricing function and passed as the original to the existing amended check.
- **Messages,** identical in C#, Rust and the Delphi command line (the checker does not compare messages):
  - Save `INVALID_REQUEST`: `Body must be a JSON object with a string customerId, a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate and an optional boolean allowPartial.`
  - Amend `INVALID_REQUEST`: `Body must be a JSON object with a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate and an optional boolean allowPartial.`
  - `ORDER_NOT_FOUND` (404): `No saved order with that number.`
  - A failure reading or writing the database: `500 STORAGE_ERROR` `The order store could not be read or written.` (Delphi command line: exit 1, message on stderr.)
- **Reset:** `POST /api/test/reset` → `204` with an empty body after deleting every order, only when the API was started with `--allow-reset`; otherwise `404` with an empty body and nothing deleted. The route is always registered, so Rust's static-file fallback never answers it.
- **API start-up options:** `--db <path>` (default: `orders-csharp.db` / `orders-rust.db` in the folder of the resolved customers file) and the bare switch `--allow-reset`. C# removes `--allow-reset` from `args` before `WebApplication.CreateBuilder`, and also treats the configuration value `allow-reset` = `true` as on (tests set it with `UseSetting`). The store opens (creating the file and schema) at start-up; failure prints a message and exits 1.
- **C# opens SQLite with `Pooling=False`** and a new connection per operation; writes use `BeginTransaction(deferred: false)`.
- **Delphi command line grammar** (`--db` is accepted by every form, required by the three new ones, and only opened by them):
  - `CreditCheckCli.exe --data <p> --products <p> [--db <p>] [--as-of <d>] [--allow-partial] <customerId> (<orderTotal> | --line … [--original-line …])` (unchanged otherwise)
  - `CreditCheckCli.exe --data <p> --products <p> --db <p> [--as-of <d>] [--allow-partial] --save <customerId> --line <id> <qty> [--line …]`
  - `CreditCheckCli.exe --data <p> --products <p> --db <p> [--as-of <d>] [--allow-partial] --amend <orderId> --line <id> <qty> [--line …]`
  - `CreditCheckCli.exe --data <p> --products <p> --db <p> --order <orderId>`
  - Exit 1 (bad arguments): `--save`/`--amend`/`--order` without `--db`; `--save` or `--amend` with a typed total or any `--original-line`; `--order` with anything after its value or with `--as-of`/`--allow-partial`. Exit 2: a 400 error. Exit 3: `CUSTOMER_NOT_FOUND` or `ORDER_NOT_FOUND` (an unparseable order number is `ORDER_NOT_FOUND`, exit 3). Exit 0: any answer, held included; stdout is the API body.
- **Pinned demo 7 line,** in `csharp/src/WholesaleOrderDesk.Api/OrderEndpoints.cs`, used by both save and amend, occurring exactly once in the C# sources: `var saved = result.Decision == "approve";` The demo replaces it with `var saved = true;`.
- **Demo hook lines,** each still exactly once:
  - C# demo 1: `p.Status == PaymentStatus.Cleared`.
  - Rust demo 2: the `open.sort_by(...)` line in `rust/src/overdue.rs`.
  - Delphi demo 3: `if Quantity >= Breaks[I].MinQuantity then`.
  - C# demo 4: `var allocated = Math.Min(line.Quantity, left[line.ProductId]);`.
  - Rust demo 5: `let credit_cents = if partial { ship_total_cents } else { order_total_cents };`.
  - Delphi demo 6: `Reduces := QuantitiesReduce and (Result.OrderTotalCents <= Result.OriginalTotalCents);`.
- **Ports:** C# 5101, Rust 5102, demo 1 5199, demo 2 5198, demo 4 5197, demo 5 5196, demo 7 5195. Demos 3 and 6 use no port.
- **Database files:** defaults `data/orders-csharp.db`, `data/orders-rust.db`, `data/orders-delphi.db` (Delphi form only); `data/*.db` is git-ignored. Tests, the checker, every demo and `check-all.ps1` use scratch files and never touch the defaults.
- **Rust on Windows:** `rusqlite` without features under `[target.'cfg(windows)'.dependencies]`; with `features = ["bundled"]` under `[target.'cfg(not(windows))'.dependencies]`. `rust/build.rs` does nothing unless `CARGO_CFG_TARGET_OS` is `windows` and `CARGO_CFG_TARGET_ENV` is `gnu`; then it asserts `%SystemRoot%\System32\winsqlite3.dll` exists, writes the 8 bytes `!<arch>\n` to `OUT_DIR/libsqlite3.a`, and prints `cargo:rustc-link-search=native=<OUT_DIR>` and `cargo:rustc-link-arg=<path of winsqlite3.dll>`. `Cargo.lock` gains only new packages: every existing entry keeps its version (the README's pins: tokio 1.44.2, tokio-util 0.7.15, mio 1.0.4, parking_lot 0.12.3, parking_lot_core 0.9.10, socket2 0.5.10). Never a blanket `cargo update`.
- **Delphi form driving:** a driver may send only WM_SETTEXT, WM_GETTEXT, BM_CLICK, CB_SETCURSEL, and WM_COMMAND/CBN_SELCHANGE with the control ID masked to 16 bits, plus WM_CLOSE to its own process. Never LVM_* or CB_GETLBTEXT or any message carrying a pointer into the driver's memory. Read list contents from screenshots.
- **Git:** identity `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>` (set); branch `release-7-saved-orders` (exists). Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Nothing is pushed. After Task 1 the scenarios fail against each language until its own task; that is expected. Unit tests and the self-test pass at every commit.

### Scenarios file format (`spec/order-scenarios.json`)

```json
{ "scenarios": [
  { "id": "OS-01", "title": "save and read back", "steps": [
    { "action": "save", "request": { "customerId": "C002", "lines": [ { "productId": "P001", "quantity": "20" } ], "asOfDate": "2026-12-01" },
      "expect": { "status": 201, "body": { "orderId": 1, "saved": true, "result": { "...": "all 20 fields" } } } },
    { "action": "read", "orderId": 1,
      "expect": { "status": 200, "body": { "orderId": 1, "customerId": "C002", "orderTotalCents": 21000, "lines": [ { "productId": "P001", "quantity": 20 } ] } } } ] },
  { "id": "OS-09", "title": "unknown orders", "steps": [
    { "action": "read", "orderId": 1, "expect": { "status": 404, "errorCode": "ORDER_NOT_FOUND" } },
    { "action": "amend", "orderId": 7, "request": { "lines": [ { "productId": "P001", "quantity": "20" } ], "asOfDate": "2026-12-01" },
      "expect": { "status": 404, "errorCode": "ORDER_NOT_FOUND" } } ] } ] }
```

A save `request` is a lines credit-check request (`customerId`, `lines`, optional `allowPartial`, `asOfDate`, in that key order); an amend `request` has `lines`, optional `allowPartial`, `asOfDate`. `orderId` is a JSON integer on `amend` and `read` steps.

## Review Focus

1. **Order number text forms:** `0`, `0000000001` (10 digits), `-1`, `+1`, ` 1`, `１` (full-width), `abc` must all be `404 ORDER_NOT_FOUND`, and `001` must find order 1. Pinned by store/parse tests in Tasks 2, 5 and 8 and API tests in Tasks 5 and 9.
2. **Request shapes:** a save with `orderTotal`, with `originalLines`, or without `lines`; an amendment with `customerId`, `orderTotal` or `originalLines` — each `400 INVALID_REQUEST` with the exact message, and nothing stored. Pinned by API tests in Tasks 5 and 9 and CLI checks in Task 3.
3. **Reset switched off:** without `--allow-reset`, `POST /api/test/reset` is `404` with an empty body and a saved order is still readable afterwards. Pinned by API tests in Tasks 5 and 9.
4. **Default database files are never touched** by tests, the checker, demos or `check-all.ps1`. Pinned by Task 11 Step 2 (no `data/*.db` before or after).
5. **Screens' modes:** Save amendment only for a loaded order; Save disabled during a release 6 unsaved amendment; changing customer ends either amendment; an unknown or malformed number shows `No order {text}.`; a saved amendment ends the amendment and keeps the lines. Pinned in Tasks 4 and 10.

---

### Task 1: Scenarios, demo 7 expectation, scenario runner, fake CLI, self-test

**Files:**
- Create: `spec/order-scenarios.json`, `spec/demo-held-order-saved-expected.json`.
- Modify: `scripts/check.ps1`, `scripts/tests/fake-cli.ps1`, `scripts/tests/test-check.ps1`, `.gitignore`.

**Interfaces:**
- Produces: the scenarios every later task is checked against; `check.ps1 -ScenariosPath <path>` (default `spec/order-scenarios.json`; `''` runs none); the summary line `<target>: <p>/<n> cases, <q>/<m> scenarios`; result-file failures whose `case` is `OS-NN.S`.

- [ ] **Step 1: Write `spec/order-scenarios.json`** in the format above, OS-01..OS-12 from the spec's table, every step's expected `status` and full `body` or `errorCode`. Each `result` is the 20-field body the matching credit check gives: where `spec/credit-check-cases.json` has a case with the same request (same customer, lines, partial flag, date, and for amendments the stored lines as `originalLines`), copy its body verbatim (OS-12's held save is CC-72); compute the rest by the release 3–6 rules. Every `result.lines` element has the 9 fields.
- [ ] **Step 2: Validate** with a throwaway scratchpad script (not committed): totals, deltas, texts, shortfalls and stored lines against the spec's table, and every copied body against its case. Expected: no differences.
- [ ] **Step 3: Write `spec/demo-held-order-saved-expected.json`,** same shape as the other demo files, target `csharp`, the 13 entries of the spec's demo 7 table in table order (`case` = step id, e.g. `OS-07.3`; `field` e.g. `lines[0].productId`).
- [ ] **Step 4: Scenario runner in `scripts/check.ps1`.** After the cases, per target, for each scenario:
  - Delphi: a new temporary file path (deleted after the scenario) passed as `--db`; each step runs the CLI per the grammar in Global Constraints. Status: exit 0 → `201` for a save whose stdout body has `saved` true, else `200`; exit 2 → `400`; exit 3 → `404`; other → `exit <n>`.
  - APIs: `POST <url>/api/test/reset` first; anything but `204` adds one failure `{target, case: null, field: 'reset'}` with the message `reset answered <status>; start the API with --allow-reset`, and no scenario runs for that target. Steps: `POST /api/orders`, `POST /api/orders/{id}/amendments`, `GET /api/orders/{id}`, bodies built as `Invoke-ApiCase` builds them.
  - Comparison: branch on whether the step expects `body` or `errorCode`. Body: objects compared field by field recursively with paths `result.decision`, `result.lines[0].allocatedQuantity`, `lines[0].quantity`; arrays of objects as now; missing/unexpected fields as now. If a body was expected and the actual body is an object with an `error` property, report `status` and `body` only. Error: `status` and `error.code` as cases do. Cases keep their current comparison and output exactly (generalise `Compare-Field` so nested objects recurse; existing case paths do not change).
  - Output `PASS <target> OS-NN` / `FAIL <target> OS-NN.S <field>: …`; a scenario passes when none of its steps failed; the summary line becomes `<target>: <p>/<n> cases, <q>/<m> scenarios`. Update the header comment.
- [ ] **Step 5: `scripts/tests/fake-cli.ps1` answers scenarios.** With `--save`, `--amend` or `--order`: read `FAKE_SCENARIOS_PATH` (default `spec/order-scenarios.json`), keep the history of this database's calls (action, orderId, request as passed) as JSON in the `--db` file; answer the expected `expect` of step k of the first scenario whose steps 1..k equal history + this call; exit 0/2/3 from the expected status (200/201 → 0, 400 → 2, 404 → 3); no match → exit 1 with `fake-cli: no matching scenario step`. Mutations: `FAKE_STEP_DECISION=<OS-NN.S>` sets `result.decision` to `"hold"`; `FAKE_STEP_ERROR=<OS-NN.S>` answers `{"error":{"code":"ORDER_NOT_FOUND","message":"fake"}}` with exit 3 instead of the body; `FAKE_STEP_QTY=<OS-NN.S>` adds 1 to `lines[0].quantity`. Update its header comment.
- [ ] **Step 6: Update `scripts/tests/test-check.ps1`.**
  - Clean full run: `delphi: 102/102 cases, 12/12 scenarios`. `Invoke-Subset` passes `-ScenariosPath ''`; every existing subset assertion changes `N/M passed` to `N/M cases, 0/0 scenarios`.
  - Scenario type guard: every `save`/`amend` body has exactly `orderId`, `saved`, `result` in that order with a 20-field `result`; every `read` body has exactly its 4 fields, integer `quantity`.
  - Three mutation runs, each with the one-case subset `CC-01` and a one-scenario subset file (`FAKE_SCENARIOS_PATH` and `-ScenariosPath` both set, so the 102 cases are not rerun): `FAKE_STEP_DECISION=OS-05.2` → exactly `FAIL delphi OS-05.2 result.decision: expected "approve", actual "hold"`; `FAKE_STEP_ERROR=OS-01.2` → exactly the two failures `status` and `body` for `OS-01.2` in the result file; `FAKE_STEP_QTY=OS-01.2` → exactly `FAIL delphi OS-01.2 lines[0].quantity: expected 20, actual 21`. Each reports `0/1 scenarios`.
  - Clear the new environment variables in `finally`.
- [ ] **Step 7: `.gitignore`** gains `data/*.db`.
- [ ] **Step 8: Run** `pwsh scripts/tests/test-check.ps1` → `check.ps1 self-test passed`. The three unit suites are untouched and need no run.
- [ ] **Step 9: Commit** `spec scripts .gitignore` with the message "Add the saved-order scenarios and run them in the checker".

---

### Task 2: Delphi order store, save/amend layer and JSON (unit tests)

**Files:**
- Create: `delphi/src/OrderStore.pas`, `delphi/src/SavedOrders.pas`, `delphi/tests/SavedOrderTests.pas`.
- Modify: `delphi/src/CreditCheckJson.pas`, `delphi/tests/CreditRulesTests.dpr` (add the three units and `FireDAC.ConsoleUI.Wait`).

**Interfaces:**
- Produces, in `OrderStore` (FireDAC units only; no Wait unit — each program adds its own):
  - `TStoredLine = record ProductId: string; Quantity: Integer; end;`
  - `TStoredOrder = record OrderId: Int64; CustomerId: string; OrderTotalCents: Int64; Lines: TArray<TStoredLine>; end;`
  - `TOrderStore = class` with `constructor Create(const DbPath: string)` (opens or creates the file and schema), `function SaveOrder(const CustomerId: string; OrderTotalCents: Int64; const Lines: TArray<TStoredLine>): Int64`, `function TryLoadOrder(OrderId: Int64; out Order: TStoredOrder): Boolean`, `procedure ReplaceOrder(OrderId, OrderTotalCents: Int64; const Lines: TArray<TStoredLine>)`, `procedure Reset`.
  - `function TryParseOrderId(const Text: string; out OrderId: Int64): Boolean;` per Global Constraints.
- Produces, in `SavedOrders`:
  - `TOrderOutcome = record Saved: Boolean; OrderId: Int64; Result: TCreditCheckResult; end;` (`OrderId` 0 for a held save.)
  - `function SaveCheckedOrder(Store: TOrderStore; const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult; const AsOf: TIsoDate; AllowPartial: Boolean): TOrderOutcome;` — `CheckPricedOrder`, then store on approve.
  - `function AmendSavedOrder(Store: TOrderStore; const Order: TStoredOrder; const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult; const AsOf: TIsoDate; AllowPartial: Boolean): TOrderOutcome;` — prices `Order.Lines` (quantity as `IntToStr`) with `PriceOrder`, `CheckAmendedOrder`, then replace on approve.
- Produces, in `CreditCheckJson`: `function OutcomeToJson(const O: TOrderOutcome; IsSave: Boolean): string;` (`orderId` `null` when `IsSave` and not `Saved`) and `function StoredOrderToJson(const O: TStoredOrder): string;`, field order per Global Constraints, `result` written by `ResultToJson`.

- [ ] **Step 1: Write the failing tests** in `SavedOrderTests.pas` (a fresh temporary file per test, deleted in teardown):
  - store: first save is 1, second 2; `Reset` then save is 1; `TryLoadOrder` of a missing id is False; a split order (P001 12, P001 8, P003 5) loads back in order; `ReplaceOrder` replaces lines and total.
  - `TryParseOrderId`: `1`, `001`, `999999999` true; `0`, `0000000001`, `-1`, `+1`, ` 1`, `１`, `abc`, `''` false.
  - layer, as of 2026-12-01 with the real data files: OS-01 save (order 1, saved, approve text); OS-02 held save (not saved, `OrderId` 0, nothing stored); OS-05 amendment (saved, `AMENDMENT_REDUCES_ORDER`, stored total 21000); OS-07 held amendment (not saved, stored lines still P001 20, total 21000).
  - JSON: OS-01 save outcome starts `{"orderId":1,"saved":true,"result":{"customerId":"C002",`; OS-02 starts `{"orderId":null,"saved":false,"result":{`; a held amendment starts `{"orderId":1,"saved":false,`; `StoredOrderToJson` of OS-03's order 2 equals `{"orderId":2,"customerId":"C002","orderTotalCents":30995,"lines":[{"productId":"P001","quantity":12},{"productId":"P001","quantity":8},{"productId":"P003","quantity":5}]}`.
- [ ] **Step 2: Build and see them fail.** `pwsh scripts/build-delphi.ps1 -Project tests` → compile errors (unknown units).
- [ ] **Step 3: Implement** per the Interfaces block and Global Constraints. Do not touch `PricingRules.pas` or `CreditRules.pas`.
- [ ] **Step 4: Run.** `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe` → all pass (177 existing plus the new ones).
- [ ] **Step 5: Commit** with the message "Add the Delphi order store".

---

### Task 3: Delphi command line saves, amends and reads (12/12 scenarios; demos 3 and 6)

**Files:**
- Modify: `delphi/CreditCheckCli.dpr` (uses `OrderStore`, `SavedOrders`, `FireDAC.ConsoleUI.Wait`).

**Interfaces:**
- Consumes: Task 2's store, layer and JSON functions.

- [ ] **Step 1: Parse** the grammar and exit-1 rules in Global Constraints (`TCliRequest` gains `DbPath`, `HasDb`, `Mode` (check/save/amend/read), `OrderIdText`). Update the header comment and `Usage`.
- [ ] **Step 2: Run** each mode: save follows the existing lines path then `SaveCheckedOrder`; amend prices lines (exit 2), parses the date (exit 2), then `TryParseOrderId` + `TryLoadOrder` (else `ORDER_NOT_FOUND` exit 3), finds the stored customer, `AmendSavedOrder`; read writes `StoredOrderToJson` or `ORDER_NOT_FOUND`. Database exceptions: stderr message, exit 1.
- [ ] **Step 3: Check by hand** (scratch `--db`): `--save C002 2500` → exit 1; `--save C002 --line P001 20 --original-line P001 1` → exit 1; `--save C002 --line P001 20` without `--db` → exit 1; `--as-of 2026-12-01 --order 1` → exit 1; `--order 1 C002` → exit 1; `--order abc` → exit 3 `ORDER_NOT_FOUND`.
- [ ] **Step 4: Shared run.** `pwsh scripts/build-delphi.ps1; pwsh scripts/check.ps1 -Target delphi` → `delphi: 102/102 cases, 12/12 scenarios`. `git status` shows no `data/*.db`.
- [ ] **Step 5: Demos.** `pwsh scripts/demo-break-off-by-one-bug.ps1` and `pwsh scripts/demo-quantities-only-reduction-bug.ps1` → each passes with its unchanged set.
- [ ] **Step 6: Commit** with the message "Save, amend and read orders from the Delphi command line".

---

### Task 4: Delphi form: Save order, Order number, Load order

**Files:**
- Modify: `delphi/src/MainForm.pas`, `delphi/src/MainForm.dfm`, `delphi/WholesaleOrderDesk.dpr` (uses `OrderStore`, `SavedOrders`, `FireDAC.VCLUI.Wait`).

**Interfaces:**
- Consumes: Task 2's store and layer.

- [ ] **Step 1: Store.** `FStore: TOrderStore` opened in `FormCreate` on `ExtractFilePath(DataPath) + 'orders-delphi.db'`, freed in `FormDestroy`; `FLoadedOrderId: Int64` (0 = none). Move the result display out of `btnCheckClick` into `ShowResult(const R: TCreditCheckResult)` so Check and Save share it.
- [ ] **Step 2: Controls,** beside Check: `btnSave: TButton` (`Save order`), `edOrderNumber: TEdit`, `btnLoadOrder: TButton` (`Load order`), `lblSaved: TLabel` (blank). `ClearResult` blanks `lblSaved`. Grow the form to fit.
- [ ] **Step 3: Rules** (spec "Screens"):
  - `btnSave` caption `Save amendment` while `FLoadedOrderId > 0`, else `Save order`; enabled while there are lines and either a loaded order or no amendment.
  - Save: price (errors as Check shows them), then `SaveCheckedOrder` → `ShowResult` + `Saved as order {n}.` / `Not saved: the order is held.`; or `AmendSavedOrder` → `ShowResult` + `Order {n} amended.` / `Not saved: the amendment is held.`, and a saved amendment ends the amendment (`CancelAmendment`, lines kept; the message stays).
  - Load order: `TryParseOrderId` + `TryLoadOrder`, else `lblSaved` `No order {text}.` (text as typed). Found: select the customer, fill the lines, set `FOriginalLines` from the stored lines, `FAmending` True, `FLoadedOrderId`, `lblAmending` `Amending order {n} ({N} lines)` (`(1 line)` singular), `btnAmend` caption `Cancel amendment`, `ClearResult`.
  - `CancelAmendment` also zeroes `FLoadedOrderId`; changing customer still cancels.
- [ ] **Step 4: Build and drive the form** under the driver rule, against a scratch copy of the data folder (so `data/orders-delphi.db` is not created): C002, P001 × 20, Save order → `Saved as order 1.`; order number 1, Load order → `Amending order 1 (1 line)`, Save amendment caption; remove the line, P001 × 30, Save amendment → APPROVE and `Order 1 amended.`, amendment ended; order number 7, Load order → `No order 7.`; start a release 6 amendment → Save disabled. Save `docs/screenshots/delphi-saved-order.png` (the amended result).
- [ ] **Step 5: Commit** with the message "Save and load orders in the Delphi form".

---

### Task 5: C# order store and endpoints (unit and API tests)

**Files:**
- Create: `csharp/src/WholesaleOrderDesk.Api/OrderStore.cs`, `csharp/src/WholesaleOrderDesk.Api/OrderEndpoints.cs`, `csharp/tests/WholesaleOrderDesk.Tests/OrderStoreTests.cs`, `csharp/tests/WholesaleOrderDesk.Tests/OrderApiTests.cs`.
- Modify: `csharp/src/WholesaleOrderDesk.Api/WholesaleOrderDesk.Api.csproj` (`<PackageReference Include="Microsoft.Data.Sqlite" Version="10.0.9" />`), `CreditCheckEndpoints.cs`, `Program.cs`, `csharp/tests/WholesaleOrderDesk.Tests/ApiTests.cs` (factory only).

**Interfaces:**
- Produces:
  - `public sealed record StoredLine(string ProductId, int Quantity);` `public sealed record StoredOrder(long OrderId, string CustomerId, long OrderTotalCents, IReadOnlyList<StoredLine> Lines);`
  - `public sealed class OrderStore(string path)` with `void EnsureCreated()`, `long Save(string customerId, long orderTotalCents, IReadOnlyList<StoredLine> lines)`, `StoredOrder? Load(long orderId)`, `void Replace(long orderId, long orderTotalCents, IReadOnlyList<StoredLine> lines)`, `void Reset()`, and `public static bool TryParseOrderId(string text, out long orderId)`.
  - `OrderEndpoints.Map(WebApplication app, IReadOnlyList<Customer> customers, IReadOnlyList<Product> products, OrderStore store, bool allowReset)`; responses `OrderOutcome(long? OrderId, bool Saved, CreditCheckResult Result)` and `StoredOrder`, with the API's existing `Json` options.
  - `CreditCheckEndpoints` exposes its request reading, pricing and checking as `internal` helpers so the order endpoints reuse them (no copied validation); `POST /api/credit-checks` behaves exactly as before.

- [ ] **Step 1: Write the failing tests.**
  - `OrderStoreTests` (temp file per test, deleted after): numbering 1, 2; reset then 1; missing → `null`; split lines round-trip in order; replace; `TryParseOrderId` table from Task 2 Step 1.
  - `OrderApiTests` (its own factory: `UseSetting("db", <temp file>)`, `UseSetting("allow-reset", "true")`, reset before each test; one more factory without `allow-reset`): OS-01 save 201 raw body starts `{"orderId":1,"saved":true,"result":{"customerId":"C002",`; OS-02 held 200 starts `{"orderId":null,"saved":false,` then read 1 → 404 `ORDER_NOT_FOUND`; OS-05 amend → 200 saved, read gives `[P001 20]`; OS-07 held amendment leaves the order; OS-11 validation order; read `0`, `0000000001`, `abc`, `%2B1` → 404 and `001` → 200; save with `orderTotal`, with `originalLines`, without `lines` → 400 `INVALID_REQUEST` with the save message, then read 1 → 404; amend with `customerId`, `orderTotal`, `originalLines` → 400 with the amend message; reset → 204 empty; without `allow-reset`: save, reset → 404 empty body, read 1 → 200.
- [ ] **Step 2: Run and see them fail.** `dotnet test csharp`.
- [ ] **Step 3: Implement** per the Interfaces block and Global Constraints, with the pinned demo 7 line used by both save and amend. In `Program.cs`: strip `--allow-reset`, read `db` and `allow-reset`, open the store (exit 1 on failure), `OrderEndpoints.Map`. Update the options comment. `ApiTests.Factory` sets a temp `db`. Do not touch `CreditRules.cs` or `StockRules.cs`.
- [ ] **Step 4: Run.** `dotnet test csharp` → all pass (268 existing plus the new ones). `git status` shows no `data/*.db`.
- [ ] **Step 5: Commit** with the message "Save, amend and read orders in the C# API".

---

### Task 6: C# parity 102/102 and 12/12; demos 1 and 4 start with a scratch database

**Files:**
- Modify: `scripts/demo-pending-bug.ps1`, `scripts/demo-full-stock-per-line-bug.ps1`.

- [ ] **Step 1: Demos 1 and 4** start their API with `--db "<scratch>/orders.db"` and `--allow-reset` (the scratch folder they already delete).
- [ ] **Step 2: Parity.** Build and start the API on 5101 as `check-all.ps1` does, plus `--db <scratch file> --allow-reset`; `pwsh scripts/check.ps1 -Target csharp -CSharpUrl http://localhost:5101` → `csharp: 102/102 cases, 12/12 scenarios`. Stop only the process you started.
- [ ] **Step 3: Demos.** `pwsh scripts/demo-pending-bug.ps1` → `exactly the expected 13 cases failed`; `pwsh scripts/demo-full-stock-per-line-bug.ps1` → `exactly the expected 4 cases failed`.
- [ ] **Step 4: Commit** with the message "Give the C# demos a scratch order database".

---

### Task 7: Demo 7, a held order saved anyway (C#)

**Files:**
- Create: `scripts/demo-held-order-saved-bug.ps1`.

**Interfaces:**
- Consumes: the pinned line (Task 5) and `spec/demo-held-order-saved-expected.json` (Task 1).

- [ ] **Step 1: Write the script by copying the shape of `scripts/demo-pending-bug.ps1`:** port 5195; edits the copy's `src/WholesaleOrderDesk.Api/OrderEndpoints.cs`, replacing the pinned line with `var saved = true;`, stopping unless it occurs exactly once; starts the API with `--db <scratch>/orders.db --allow-reset`; headline lines are those of `OS-02.`; compares against the new expectation file; reports `Demo passed: exactly the expected 6 steps failed` (count of distinct `case` values).
- [ ] **Step 2: Run it.** `pwsh scripts/demo-held-order-saved-bug.ps1` → `csharp: 102/102 cases, 9/12 scenarios` and `Demo passed: exactly the expected 6 steps failed`. `git status` shows no change under `csharp/`.
- [ ] **Step 3: Commit** with the message "Add demo 7: a held order saved anyway".

---

### Task 8: Rust order store, SQLite linking and lockfile

**Files:**
- Create: `rust/build.rs`, `rust/src/orders.rs`.
- Modify: `rust/Cargo.toml`, `rust/Cargo.lock`, `rust/src/lib.rs` (`pub mod orders;` and re-exports).

**Interfaces:**
- Produces, in `orders.rs`:
  - `#[derive(Debug, Clone, PartialEq, Serialize)] #[serde(rename_all = "camelCase")] pub struct StoredLine { pub product_id: String, pub quantity: i64 }`
  - `… pub struct StoredOrder { pub order_id: i64, pub customer_id: String, pub order_total_cents: i64, pub lines: Vec<StoredLine> }` (same derives)
  - `pub struct OrderStore` (a `Mutex<rusqlite::Connection>`) with `pub fn open(path: &Path) -> rusqlite::Result<Self>`, `pub fn open_in_memory() -> rusqlite::Result<Self>`, `pub fn save(&self, customer_id: &str, order_total_cents: i64, lines: &[StoredLine]) -> rusqlite::Result<i64>`, `pub fn load(&self, order_id: i64) -> rusqlite::Result<Option<StoredOrder>>`, `pub fn replace(&self, order_id: i64, order_total_cents: i64, lines: &[StoredLine]) -> rusqlite::Result<()>`, `pub fn reset(&self) -> rusqlite::Result<()>`.
  - `pub fn parse_order_id(text: &str) -> Option<i64>`.

- [ ] **Step 1: Dependencies.** `Cargo.toml` per Global Constraints ("Rust on Windows"); write `build.rs` per the same. Run `cargo build --manifest-path rust/Cargo.toml` once without `--locked` to add the new packages; `git diff rust/Cargo.lock` shows only added `[[package]]` entries and the new dependency lines of the root package. If an existing version would change, stop and report.
- [ ] **Step 2: Write the failing tests** in `orders.rs`'s test module (`open_in_memory`; one test through `open` on a temp file, removed after): numbering 1, 2; reset then 1; missing → `None`; split lines round-trip; replace; `parse_order_id` table from Task 2 Step 1; `SELECT sqlite_version()` succeeds.
- [ ] **Step 3: Run and see them fail,** then implement.
- [ ] **Step 4: Run.** `cargo test --manifest-path rust/Cargo.toml --locked` → all pass (65 + 35 existing plus the new ones).
- [ ] **Step 5: Commit** with the message "Add the Rust order store".

---

### Task 9: Rust order endpoints, options, parity, demos 2 and 5

**Files:**
- Modify: `rust/src/api.rs`, `rust/src/main.rs`, `rust/tests/api.rs`, `scripts/demo-newest-first-bug.ps1`, `scripts/demo-whole-order-credit-bug.ps1`.

**Interfaces:**
- Consumes: Task 8's store.
- Produces: `pub fn router(customers: Arc<Vec<Customer>>, products: Arc<Vec<Product>>, store: Arc<OrderStore>, allow_reset: bool, web_dir: PathBuf) -> Router`; routes `POST /api/orders`, `GET /api/orders/{order_id}`, `POST /api/orders/{order_id}/amendments`, `POST /api/test/reset`. The credit-check handler's parsing, pricing and checking become shared helpers (no copied validation); its behaviour is unchanged.

- [ ] **Step 1: Write the API tests:** the same list as Task 5 Step 1's `OrderApiTests` (for multi-request tests, build one router from one `Arc<OrderStore>` and clone it per request); existing tests build their router with `OrderStore::open_in_memory()` and `allow_reset` false.
- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement** per Global Constraints. `main.rs` takes `--db <path>` and `--allow-reset`, opens the store (exit 1 with a message on failure). Do not touch `overdue.rs` or the demo 5 line.
- [ ] **Step 4: Demos 2 and 5** start their API with `--db "<scratch>/orders.db" --allow-reset`.
- [ ] **Step 5: Run tests and parity.** `cargo test --manifest-path rust/Cargo.toml --locked`; start the API on 5102 with a scratch `--db` and `--allow-reset`; `pwsh scripts/check.ps1 -Target rust -RustUrl http://localhost:5102` → `rust: 102/102 cases, 12/12 scenarios`. Then `pwsh scripts/demo-newest-first-bug.ps1` → `exactly the expected 5 cases failed`; `pwsh scripts/demo-whole-order-credit-bug.ps1` → `exactly the expected 3 cases failed`.
- [ ] **Step 6: Commit** with the message "Save, amend and read orders in the Rust API".

---

### Task 10: Browser page: Save order, Order number, Load order

**Files:**
- Modify: `web/index.html`, `web/app.js`, `web/styles.css`.

- [ ] **Step 1: Controls and rules** as Task 4 Steps 2–3: `#save` (`Save order` / `Save amendment`), `#order-number`, `#load-order`, `#saved` (message line, cleared with the result). Save posts to `/api/orders` or `/api/orders/{n}/amendments` and shows `result` as Check does; Load order gets `/api/orders/{text}` (the typed text, URL-encoded) and on 404 shows `No order {text}.`; a loaded order selects the customer, fills the lines and starts an amendment labelled `Amending order {n} ({N} lines)`. Export `savedMessage(outcome, isAmendment)` beside `formatAmendment` for the Node check.
- [ ] **Step 2: Layout.** Desktop: nothing wraps awkwardly; 375px: no sideways scroll (the existing `.lines-wrap` scroll excepted).
- [ ] **Step 3: Browser check against both backends** (each started with a scratch `--db`): the Task 4 Step 4 walk-through. Save the C# amended result as `docs/screenshots/web-saved-order.jpg`.
- [ ] **Step 4: Commit** with the message "Save and load orders in the browser page".

---

### Task 11: check-all, CI, README

**Files:**
- Modify: `scripts/check-all.ps1`, `.github/workflows/ci.yml`, `README.md`.

- [ ] **Step 1: `check-all.ps1`:** a `'Delphi CLI rejects --save without --db'` step (same shape as the other CLI steps; `C002` → `--save C002 --line P001 20`, exit 1 expected); both APIs started with `--db (Join-Path $scratch 'orders-<stack>.db')` and `--allow-reset`; `$Demo7Port = 5195` in the port checks; demo 7 after demo 6 (`'Demo 7: a held order saved anyway (C#)'`); header comment lists all seven demos.
- [ ] **Step 2: Run everything.** Note whether any `data/*.db` exists, run `pwsh scripts/check-all.ps1`, and check none appeared. Expected: exit 0; `102/102 cases, 12/12 scenarios` for Delphi, C# and Rust; all seven demos pass; self-test and the three unit suites pass. Record the exact counts.
- [ ] **Step 3: CI:** both "Start API" steps add `--db "$RUNNER_TEMP/orders-<stack>.db" --allow-reset`.
- [ ] **Step 4: README.** A release 7 section in the style of release 6's: scope (a record only, why); the endpoints, options and command-line forms; the database files and reset; the scenarios; demo 7 beside demos 1–6; both screenshots; measured results dated 4 December 2026 from Step 2 (release 6's labelled as history); a "Not proven for release 7" line; "Building on Windows (Rust)" explains the `winsqlite3.dll` linking and the bundled SQLite off Windows; later releases list loses saved orders and gains "open orders count against credit and stock".
- [ ] **Step 5: Commit** with the message "Run demo 7 in check-all and document release 7".
