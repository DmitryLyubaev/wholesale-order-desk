# Release 5: Partial Fulfilment Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the clerk mark a lines order "ship what's in stock" (`allowPartial`), so the goods on hand ship, the rest go on back order, and credit is checked against what ships. Delphi, C# and Rust do this identically; the shared cases grow to 87; a fifth failure demo (Rust) is added.

**Architecture:**
- **Shared files first.** Every existing 200 body gains two null fields, 11 cases are added, demo 4's expectation gains CC-84, demo 5 gets its expectation file, and the checker forwards `allowPartial`. The self-test and its fake command line move with them.
- **Each language, in turn,** extends its credit check: the priced check takes an `allowPartial` flag, computes the ship and back-order amounts from the allocated lines (release 4's allocation is unchanged), decides whether partial applies, and uses the ship amount as the credit amount when it does. The result gains two nullable fields after `lines`.
- **Each shell then carries the flag:** the Delphi command line gets `--allow-partial`, both APIs parse `allowPartial`, and both screens get a "Ship what's in stock" checkbox and a ship / back-order line.

**Tech Stack:** unchanged.
- Delphi: 10.2 `dcc32`, via `scripts/build-delphi.ps1`.
- C#: .NET 10.
- Rust: stable, GNU host, always `--locked`, **no new crates**, `Cargo.lock` unchanged.
- Browser page: plain HTML/JS.
- Scripts: PowerShell 7.

**Spec:** `docs/superpowers/specs/2026-12-03-partial-fulfilment-design.md` (commit `14edf4a`). It builds on the release 1–4 designs in the same folder. Its case tables, texts and demo tables are authoritative: copy their values exactly and do not recompute them.

## Global Constraints

- **Everything from releases 1–4 still holds:** integer cents in 64-bit integers; ASCII-only grammars and locale-free money text; exact, case-sensitive checker comparison and explicit `null`s; the UTC default date; the validation order; the release 4 allocation walk; the 9-field line object.
- **Request:**
  - `allowPartial` is optional; absent means false.
  - Present with any JSON value other than `true` or `false` (a string, a number, `null`) is `400 INVALID_REQUEST`.
  - Present together with `orderTotal`, either value, is `400 INVALID_REQUEST`.
  - The `INVALID_REQUEST` message becomes, identically in C# and Rust:
    `Body must be a JSON object with a string customerId, exactly one of a string orderTotal or a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate, and an optional boolean allowPartial (with lines only).`
- **Amounts** (lines order with `allowPartial` true only; otherwise both `null`):
  - `shipTotalCents` = Σ `allocatedQuantity × unitPriceCents`;
  - `backOrderTotalCents` = Σ `shortQuantity × unitPriceCents`.
  - `orderTotalCents` is still the whole order. Prices are unchanged.
- **Partial applies** when `allowPartial` is true **and** some line has `allocatedQuantity` > 0 **and** some line has `shortQuantity` > 0. Otherwise decision, reasonCode, shortfallCents, holdReasons and reasonText are exactly release 4's.
- **When partial applies:**
  - Credit amount = `shipTotalCents`. `EXCEEDS_AVAILABLE_CREDIT` when it is above available credit; `shortfallCents` = credit amount − available.
  - `OVERDUE_INVOICE` unchanged. `INSUFFICIENT_STOCK` is never added.
  - **Sentence order:** overdue, credit, back order, pending. No stock sentence.
  - Credit sentence first: `Held: the shipment exceeds available credit of {available} by {shortfall}.`
  - Credit sentence after overdue (unchanged): `It also exceeds available credit of {available} by {shortfall}.`
  - Approve: `Approved: ships {ship} now, within available credit of {available}.`
  - Back order, always: `{backorder} on back order.`
  - Pending (unchanged): `{pending} in pending payments not yet counted.` closes any hold with pending > 0.
- **Success body: 18 fields,** the 16 of release 4 in order (`lines` 16th), then `shipTotalCents`, `backOrderTotalCents` (integer or `null`).
- **Delphi command line:** `--data <p> --products <p> [--as-of <date>] [--allow-partial] <customerId> (<orderTotal> | --line <id> <qty> [--line ...])`. `--allow-partial` sits after the optional `--as-of` and before the customer id; with a typed total it is a bad argument (exit 1).
- **Demo hook lines,** each occurring exactly once:
  - C# demo 1 (unchanged): `p.Status == PaymentStatus.Cleared`.
  - Rust demo 2 (unchanged): the `open.sort_by(...)` line in `rust/src/overdue.rs`.
  - Delphi demo 3 (unchanged): `if Quantity >= Breaks[I].MinQuantity then`.
  - C# demo 4 (unchanged): `var allocated = Math.Min(line.Quantity, left[line.ProductId]);`.
  - Rust demo 5 (new), in `rust/src/rules.rs`: `let credit_cents = if partial { ship_total_cents } else { order_total_cents };`. The demo replaces it with `let credit_cents = order_total_cents;`. `partial` (bool), `ship_total_cents` and `order_total_cents` (i64) must be in scope there, and `ship_total_cents` must still be used elsewhere (it goes into the result), so the edited copy builds.
- **Ports:** C# 5101, Rust 5102, demo 1 5199, demo 2 5198, demo 4 5197, demo 5 5196. Demo 3 uses no port.
- **Delphi form driving:** a driver may send only WM_SETTEXT, WM_GETTEXT, BM_CLICK, CB_SETCURSEL, and WM_COMMAND/CBN_SELCHANGE with the control ID masked to 16 bits. Never LVM_* or CB_GETLBTEXT or any message carrying a pointer into the driver's memory. Read list contents from screenshots.
- **Git:**
  - Identity `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>`, already set. Branch `release-5-partial-fulfilment`, already created.
  - Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
  - Nothing is pushed.
  - After Task 1, the shared cases fail against each language until its own task updates it. That is expected and not a gate. Unit tests and the self-test must pass at every commit.

### Shared partial table (every language's unit tests, through the priced check)

C002 as of 2026-12-01 unless stated. "on" = allowPartial true.

| Customer | Lines | Partial | ship / back | decision, holdReasons, shortfall | reasonText |
|---|---|---|---|---|---|
| C002 | P001:"61" | on | 54000 / 900 | approve, `[]`, 0 | `Approved: ships $540.00 now, within available credit of $3,000.00. $9.00 on back order.` |
| C002 | P001:"60" | on | 54000 / 0 | approve, `[]`, 0 | `Approved: order is within available credit of $3,000.00.` |
| C002 | P006:"2", P001:"60" | on | 54000 / 360000 | approve, `[]`, 0 | `Approved: ships $540.00 now, within available credit of $3,000.00. $3,600.00 on back order.` |
| C002 | P006:"2", P001:"60" | off | null / null | hold, `[EXCEEDS_AVAILABLE_CREDIT, INSUFFICIENT_STOCK]`, 114000 | `Held: order exceeds available credit of $3,000.00 by $1,140.00. There is also not enough stock of P006 (2 ordered, 0 available).` |
| C002 | P004:"6" | on | 920000 / 460000 | hold, `[EXCEEDS_AVAILABLE_CREDIT]`, 620000 | `Held: the shipment exceeds available credit of $3,000.00 by $6,200.00. $4,600.00 on back order.` |
| C002 | P006:"1" | on | 0 / 180000 | hold, `[INSUFFICIENT_STOCK]`, 0 | `Held: not enough stock of P006 (1 ordered, 0 available).` |
| C006, 2027-01-15 | P001:"61" | on | 54000 / 900 | hold, `[OVERDUE_INVOICE, EXCEEDS_AVAILABLE_CREDIT]`, 74000 | `Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $740.00. $9.00 on back order.` |
| C001 | P004:"6" | on | 920000 / 460000 | hold, `[EXCEEDS_AVAILABLE_CREDIT]`, 670000 | `Held: the shipment exceeds available credit of $2,500.00 by $6,700.00. $4,600.00 on back order. $700.00 in pending payments not yet counted.` |

C001 as of 2026-12-01 has available credit 250000, pending 70000 and nothing overdue (release 4's text table relies on the same). A typed-total check (`CheckCredit` / `Check` / `check_credit`) always gives `null` for both new fields.

## Review Focus

1. **`allowPartial: false` must behave exactly like an absent flag,** fields `null` included, not `0`. Pinned by CC-80 and CC-85, and by an API test per language that sends `false` on a lines order.
2. **"Nothing ships" must not approve or drop the stock hold,** and must check credit against the whole order. Pinned by CC-82, CC-86 and the P006:"1" row.
3. **`allowPartial` with a typed total, or with a non-boolean value (`"true"`, `1`, `null`),** must be `400 INVALID_REQUEST` in both APIs and exit 1 in the Delphi command line. Pinned by API tests in Tasks 5 and 7 and a CLI test in Task 2.
4. **A partial hold for a customer with pending payments** ends with the back-order sentence and then the pending sentence. No shared case reaches it; pinned by the C001 row in every language.
5. **The screens:** the checkbox must be disabled with no lines, cleared when the last line goes, and toggling it must clear the result. The ship / back-order line must be hidden when the amounts are `null`. Pinned in Tasks 3 and 9.

---

### Task 1: 87 cases, checker forwarding, fake CLI, self-test, demo expectations

**Files:**
- Modify: `spec/credit-check-cases.json`, `spec/demo-full-stock-per-line-expected.json`, `scripts/check.ps1`, `scripts/tests/fake-cli.ps1`, `scripts/tests/test-check.ps1`, `docs/superpowers/specs/2026-11-30-stock-allocation-design.md` (append an "Amendments" section only).
- Create: `spec/demo-whole-order-credit-expected.json`.

**Interfaces:**
- Produces: the cases every later task is checked against. A case's `request` may now hold `"allowPartial": true|false`.

- [ ] **Step 1: Amend and extend `spec/credit-check-cases.json`.**
  - Append the spec's fourth `amendments` entry, verbatim.
  - Every existing 200 body gains `"shipTotalCents": null, "backOrderTotalCents": null` after `lines`. Change nothing else.
  - Append CC-77..CC-87 from the spec's tables: `allowPartial` goes in `request` after `lines` (before `asOfDate`); every 200 body has all 18 fields in order and every line 9; the C002 and C006 bases and the "Priced quantities" note come from the spec; CC-87 uses the existing error shape.
- [ ] **Step 2: Validate the arithmetic** with a throwaway scratchpad script (not committed). For each new case: line totals = quantity × reached price; order total = Σ line totals; allocation follows the walk; ship and back order per the formulas; ship + back = order total when not null; shortfall per the rule. Expected: no differences from the spec.
- [ ] **Step 3: Demo expectations.**
  - `spec/demo-full-stock-per-line-expected.json` gains 5 entries for CC-84, target `csharp`: `lines[1].allocatedQuantity`, `lines[1].shortQuantity`, `shipTotalCents`, `backOrderTotalCents`, `reasonText` (20 entries in all).
  - Create `spec/demo-whole-order-credit-expected.json`, same shape, target `rust`, 9 entries: CC-79 `decision`, `reasonCode`, `reasonText`, `shortfallCents`, `holdReasons`; CC-81 `reasonText`, `shortfallCents`; CC-83 `reasonText`, `shortfallCents`.
- [ ] **Step 4: `scripts/check.ps1` forwards the flag.**
  - API: when the case request has `allowPartial`, add it to the body as a JSON boolean with the case's value (after `lines`).
  - CLI: when it is `true`, add `--allow-partial` after the optional `--as-of` pair and before the customer id. `false` adds nothing.
- [ ] **Step 5: `scripts/tests/fake-cli.ps1` learns the switch.** Accept `--allow-partial` as a flag (not positional). A case matches only when its `request.allowPartial -eq $true` equals whether the switch was given, on top of the existing customer, total/lines and as-of matching. Update its header comment.
- [ ] **Step 6: Update `scripts/tests/test-check.ps1`.**
  - The clean full run expects `delphi: 87/87 passed`.
  - The type guard covers 55 success bodies, each with exactly 18 fields.
  - `shipTotalCents` and `backOrderTotalCents` are a named exception to the `*Cents` integer rule: integer or `null`.
  - Add one assertion that the clean run passed `--allow-partial` through: a subset run of `CC-77` alone passes (it only matches with the switch).
  - Keep every existing mutation.
- [ ] **Step 7: Append the dated Amendments section to the release 4 design:** 3 December 2026, every 200 body gained the two null fields, demo 4's expected set gained CC-84, pointer to the release 5 design.
- [ ] **Step 8: Run the self-test and all three unit suites.**
  - `pwsh scripts/tests/test-check.ps1`
  - `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe`
  - `dotnet test csharp`
  - `cargo test --manifest-path rust/Cargo.toml --locked`

  Expected: all pass (no implementation reads the cases file in its unit tests).
- [ ] **Step 9: Commit** `spec scripts docs/superpowers/specs/2026-11-30-stock-allocation-design.md` with the message "Add the release 5 partial cases and forward allowPartial".

---

### Task 2: Delphi rules, JSON and command line (CLI passes 87/87; demo 3 unchanged)

**Files:**
- Modify: `delphi/src/CreditRules.pas`, `delphi/src/CreditCheckJson.pas`, `delphi/CreditCheckCli.dpr`, `delphi/tests/CreditRulesTestCases.pas`.

**Interfaces:**
- Produces:
  - `TCreditCheckResult` gains, after `Lines`: `HasPartialTotals: Boolean; ShipTotalCents, BackOrderTotalCents: Int64;`.
  - `function CheckPricedOrder(const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult; const AsOf: TIsoDate; AllowPartial: Boolean = False): TCreditCheckResult;`
  - `CheckCredit` leaves `HasPartialTotals` False.
  - JSON writes `"shipTotalCents"` and `"backOrderTotalCents"` after `"lines"`, `null` when `HasPartialTotals` is False.

- [ ] **Step 1: Write the failing tests:** every row of the shared partial table through `CheckPricedOrder` (ship, back, decision, holdReasons, reasonCode, shortfall, reasonText); `CheckCredit` leaves both null in JSON; a JSON test asserting the 18 keys in order for a partial result; argument-parser tests if the CLI parser is reachable from the test project, otherwise Step 5 covers it.
- [ ] **Step 2: Build the tests and see them fail.** `pwsh scripts/build-delphi.ps1 -Project tests`. Expected: compile errors (unknown fields, too many arguments).
- [ ] **Step 3: Implement.** `CheckWithStock` takes the credit amount and a "partial applies" flag with the two amounts; `CheckPricedOrder` computes the amounts from the allocated lines, decides "partial applies", and passes `[]` shortages when it applies. Text follows the Global Constraints.
- [ ] **Step 4: Run the unit tests.** `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe`. Expected: all pass (143 existing plus the new ones).
- [ ] **Step 5: Command line.** `TCliRequest` gains `AllowPartial: Boolean`. `TryParseArguments` accepts `--allow-partial` in the position fixed by the Global Constraints and fails (exit 1) when it is followed by a typed total. Update the usage comment and text. Check by hand: `delphi/bin/CreditCheckCli.exe --data data/customers.json --products data/products.json --allow-partial C002 2500` exits 1.
- [ ] **Step 6: Run the shared cases and demo 3.** `pwsh scripts/build-delphi.ps1; pwsh scripts/check.ps1 -Target delphi` → `delphi: 87/87 passed`. Then `pwsh scripts/demo-break-off-by-one-bug.ps1` → passes with its unchanged set.
- [ ] **Step 7: Commit** with the message "Ship what is in stock in Delphi".

---

### Task 3: Delphi form checkbox and shipment line

**Files:**
- Modify: `delphi/src/MainForm.pas`, `delphi/src/MainForm.dfm`.

**Interfaces:**
- Consumes: Task 2's `CheckPricedOrder(..., AllowPartial)` and the three new result fields.

- [ ] **Step 1: Add `chkShipPartial: TCheckBox`,** caption `Ship what's in stock`, on the Check row, unchecked and disabled at start. Enabled exactly while `lvLines` has at least one line; removing the last line unchecks and disables it. Its `OnClick` calls `ClearResult`. Tab order: after the as-of date, before Check.
- [ ] **Step 2: Add `lblShipment: TLabel`** under `lblAvailable`. After Check, when `HasPartialTotals`, it reads `Ships {ship} · Back order {backorder}` (`FormatMoney`); otherwise blank. `ClearResult` blanks it.
- [ ] **Step 3: Pass the flag.** `btnCheckClick` passes `chkShipPartial.Checked` to `CheckPricedOrder` for a lines order.
- [ ] **Step 4: Build and drive the form,** under the driver rule in Global Constraints (BM_CLICK for the checkbox).
  - C002, P006 × 2 and P001 × 60, box ticked, Check. Expected: APPROVE, `Ships $540.00 · Back order $3,600.00`, and the CC-79 text. Save `docs/screenshots/delphi-partial.png`.
  - Untick: the result clears. Check again: HOLD and the CC-80 text, shipment line blank.
- [ ] **Step 5: Commit** with the message "Add ship what's in stock to the Delphi form".

---

### Task 4: C# core: partial amounts and decision

**Files:**
- Modify: `csharp/src/WholesaleOrderDesk.Core/Models.cs`, `CreditRules.cs`, `csharp/tests/WholesaleOrderDesk.Tests/CreditRulesTests.cs`.

**Interfaces:**
- Produces:
  - `CreditCheckResult` gains `long? ShipTotalCents, long? BackOrderTotalCents` as its last two positional parameters.
  - `CreditRules.CheckPricedOrder(Customer c, IReadOnlyList<Product> catalogue, PricingResult priced, DateOnly asOf, bool allowPartial = false)`.
  - `Check` gives `null` for both.

- [ ] **Step 1: Write the failing tests:** every row of the shared partial table; `Check` gives nulls; `ResultSerializesSixteenCamelCaseKeysWithExplicitNulls` becomes an 18-key test (rename to `…Eighteen…`) with the two new keys last. In `ApiTests.cs`, `OverdueAndOverLimitGivesSixteenFieldsAndBothReasons`, `ApproveWritesExplicitNullOldestOverdueInvoice` and `LinesOrderGivesSixteenFieldsAndNineFieldLines` move to 18 fields (rename `Sixteen` → `Eighteen`), asserting the two new keys last and `null`; they share the test run, so they move here.
- [ ] **Step 2: Run and see them fail.** `dotnet test csharp`.
- [ ] **Step 3: Implement** per the Interfaces block and Global Constraints. `Evaluate` takes the credit amount and the partial split; the one positional construction (`CreditRules.cs`) passes the two amounts. Do not touch `StockRules.cs` (demo 4's hook).
- [ ] **Step 4: Run.** `dotnet test csharp`. Expected: all pass.
- [ ] **Step 5: Commit** with the message "Ship what is in stock in the C# core".

---

### Task 5: C# API parses allowPartial; parity 87/87; demos 1 and 4

**Files:**
- Modify: `csharp/src/WholesaleOrderDesk.Api/CreditCheckEndpoints.cs`, `csharp/tests/WholesaleOrderDesk.Tests/ApiTests.cs`.

**Interfaces:**
- Consumes: Task 4's `CheckPricedOrder(..., allowPartial)`.
- Produces: `CheckRequest` gains `bool AllowPartial`.

- [ ] **Step 1: Write the API tests.**
  - A raw-JSON CC-79 request with `"allowPartial":true` ends `"shipTotalCents":54000,"backOrderTotalCents":360000}`.
  - The same lines with `"allowPartial":false` give both `null` and the CC-80 text.
  - `400 INVALID_REQUEST` with the new message for: `"allowPartial":"true"`, `"allowPartial":1`, `"allowPartial":null`, and `"allowPartial":true` with `orderTotal`, and `"allowPartial":false` with `orderTotal`.
- [ ] **Step 2: Run and see them fail.** `dotnet test csharp`.
- [ ] **Step 3: Implement** in `TryReadRequest`: if `allowPartial` is present, it must be `True` or `False` and `lines` must be the order form; pass it to `CheckPricedOrder`. Replace the message in both places it is built.
- [ ] **Step 4: Run.** `dotnet test csharp`. Expected: all pass.
- [ ] **Step 5: Parity.** Start the API on 5101 (as `check-all.ps1` does) and run `pwsh scripts/check.ps1 -Target csharp -CSharpUrl http://localhost:5101` → `csharp: 87/87 passed`. Stop only the process you started.
- [ ] **Step 6: Demos.** `pwsh scripts/demo-pending-bug.ps1` → unchanged set passes. `pwsh scripts/demo-full-stock-per-line-bug.ps1` → `exactly the expected 4 cases failed`.
- [ ] **Step 7: Commit** with the message "Accept allowPartial in the C# API".

---

### Task 6: Rust library: partial amounts and decision, with the demo 5 hook

**Files:**
- Modify: `rust/src/rules.rs`, the `check_priced_order` call in `rust/src/api.rs` (pass `false` for now), and the three field-count tests in `rust/tests/api.rs`.

**Interfaces:**
- Produces:
  - `CreditCheckResult` gains `pub ship_total_cents: Option<i64>, pub back_order_total_cents: Option<i64>` after `lines`.
  - `pub fn check_priced_order(c: &Customer, products: &[Product], order: PricedOrder, as_of: &IsoDate, allow_partial: bool) -> CreditCheckResult`.
  - `check_credit` unchanged in signature; both new fields `None`.
  - The demo 5 hook line exactly as in Global Constraints, once, in `rules.rs`.

- [ ] **Step 1: Write the failing tests** in `rules.rs`'s test module: every row of the shared partial table; `check_credit` gives `None`s; `result_serializes_exactly_the_sixteen_contract_fields` becomes `…eighteen…` with the two keys last and `null` (check order on the raw serialized text, not on `serde_json::Value`, which sorts keys). In `rust/tests/api.rs`, `overdue_and_over_limit_gives_sixteen_fields_and_both_reasons`, `approve_writes_explicit_null_oldest_overdue_invoice` and `cc46_two_lines_over_http` move to 18 fields (rename `sixteen` → `eighteen` where named); `cargo test` runs them too, so they move here.
- [ ] **Step 2: Run and see them fail.** `cargo test --manifest-path rust/Cargo.toml --locked`.
- [ ] **Step 3: Implement.** `evaluate` gains the partial split; the hook line chooses the credit amount; text per the Global Constraints. Do not touch `overdue.rs` (demo 2's hook).
- [ ] **Step 4: Run.** `cargo test --manifest-path rust/Cargo.toml --locked`. Expected: all pass.
- [ ] **Step 5: Commit** with the message "Ship what is in stock in the Rust library".

---

### Task 7: Rust API parses allowPartial; parity 87/87; demo 2 unchanged

**Files:**
- Modify: `rust/src/api.rs`, `rust/tests/api.rs`.

- [ ] **Step 1: Write the API tests:** the same CC-79 / `false` / five `INVALID_REQUEST` tests as Task 5 Step 1.
- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement** in `create_credit_check`: validate `allowPartial` as in Global Constraints and pass it on; replace the message.
- [ ] **Step 4: Run tests and parity.** `cargo test --manifest-path rust/Cargo.toml --locked`; start the API on 5102; `pwsh scripts/check.ps1 -Target rust -RustUrl http://localhost:5102` → `rust: 87/87 passed`.
- [ ] **Step 5: Demo 2.** `pwsh scripts/demo-newest-first-bug.ps1` → unchanged set passes. `git diff --stat rust/Cargo.lock` is empty.
- [ ] **Step 6: Commit** with the message "Accept allowPartial in the Rust API".

---

### Task 8: Demo 5, credit checked against the whole order (Rust)

**Files:**
- Create: `scripts/demo-whole-order-credit-bug.ps1`.

**Interfaces:**
- Consumes: the hook line from Task 6 and `spec/demo-whole-order-credit-expected.json` from Task 1.

- [ ] **Step 1: Write the script by copying the shape of `scripts/demo-newest-first-bug.ps1`.** Default port 5196. In the copy's `rules.rs`, replace the hook line with `let credit_cents = order_total_cents;`; stop unless the original occurs exactly once. Headline case CC-79. Compare against the new expectation file. The `finally` deletes the copy and stops only the API it started.
- [ ] **Step 2: Run it.** `pwsh scripts/demo-whole-order-credit-bug.ps1` → `Demo passed: exactly the expected 3 cases failed`. `git status` shows no change under `rust/`.
- [ ] **Step 3: Commit** with the message "Add demo 5: credit checked against the whole order".

---

### Task 9: Browser page checkbox and shipment line

**Files:**
- Modify: `web/index.html`, `web/app.js`, `web/styles.css`.

- [ ] **Step 1: Add the checkbox** `#partial` with the label `Ship what's in stock` on the Check row. Same enable, uncheck and clear rules as Task 3 Step 1. The request carries `"allowPartial": true` only when it is ticked on a lines order.
- [ ] **Step 2: Add `#shipment`** under the available-credit line: `Ships {ship} · Back order {backorder}` when both fields are not `null`, hidden otherwise. The page never computes the amounts.
- [ ] **Step 3: Layout.** At desktop width the Check row fits on one line; at 375px nothing scrolls sideways.
- [ ] **Step 4: Browser check against both backends:** the Task 3 scenario (CC-79 ticked: APPROVE, the shipment line and the CC-79 text; untick clears; CC-80 holds with no shipment line). Save the C# CC-79 screenshot as `docs/screenshots/web-partial.jpg`.
- [ ] **Step 5: Commit** with the message "Add ship what's in stock to the browser page".

---

### Task 10: check-all runs demo 5; README release 5

**Files:**
- Modify: `scripts/check-all.ps1`, `README.md`.

- [ ] **Step 1: `check-all.ps1`:** `[int]$Demo5Port = 5196`, `Assert-PortFree $Demo5Port`, run demo 5 after demo 4 (`'Demo 5: credit checked against the whole order (Rust)'`), header comment lists all five demos.
- [ ] **Step 2: Run everything.** `pwsh scripts/check-all.ps1`. Expected: exit 0; 87/87 for Delphi, C# and Rust; all five demos pass; the self-test and all three unit suites pass. Record the exact counts it prints.
- [ ] **Step 3: README.** Add a release 5 section in the style of release 4's:
  - **Scope:** the clerk's per-order choice; what ships and what is back-ordered, priced at the quoted price; credit on what ships; overdue still holds; nothing short or nothing shipping reads as release 4; nothing stored.
  - **Changes:** the dated amendment (two null fields on every 200 body), 87 cases, the `--allow-partial` switch and the request flag.
  - **Demos:** demo 5 beside demos 1–4, and a dated note that demo 4's expected set gained CC-84.
  - **Screenshots:** both partial screenshots.
  - **Measured results:** dated 3 December 2026, from Step 2; release 4's figures labelled as history.
  - **Proof:** a "Not proven for release 5" line in the style of release 4's.
  - **Later releases:** remove partial fulfilment from the list.
- [ ] **Step 4: Commit** with the message "Run demo 5 in check-all and document release 5".
