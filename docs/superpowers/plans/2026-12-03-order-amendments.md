# Release 6: Order Amendments Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the clerk check an amendment: a lines request may carry `originalLines` (the order as placed). A pure reduction is approved as it stands; anything else is a fresh check whose text ends with what the amendment adds or takes off. Delphi, C# and Rust do this identically; the shared cases grow to 102; a sixth failure demo (Delphi) is added.

**Architecture:**
- **Shared files first.** Every existing 200 body gains two null fields, 15 cases are added, demo 6 gets its expectation file, and the checker forwards `originalLines`. The self-test and its fake command line move with them.
- **Each language, in turn,** adds one wrapper over its existing priced check: `CheckAmendedOrder` / `check_amended_order` takes the priced amended order and the priced original order, runs the existing priced check unchanged, fills the two new amounts, then either replaces the decision with the reduction approval or appends the amendment sentence. Pricing, allocation and partial fulfilment are untouched, and original lines are priced with the existing pricing function, so no demo hook line gains a second copy.
- **Each shell then carries the original lines:** the Delphi command line gets `--original-line`, both APIs parse `originalLines`, and both screens get a Start/Cancel amendment button, a label and a result line.

**Tech Stack:** unchanged.
- Delphi: 10.2 `dcc32`, via `scripts/build-delphi.ps1`. No inline `var`.
- C#: .NET 10, xUnit.
- Rust: stable, always `--locked`, **no new crates**, `Cargo.lock` unchanged.
- Browser page: plain HTML/JS. Scripts: PowerShell 7.

**Spec:** `docs/superpowers/specs/2026-12-03-order-amendments-design.md` (commit `2285def`). It builds on the release 1–5 designs in the same folder. Its case tables, texts and demo tables are authoritative: copy their values exactly and do not recompute them.

## Global Constraints

- **Everything from releases 1–5 still holds:** integer cents in 64-bit integers; ASCII-only grammars and locale-free money text; exact, case-sensitive checker comparison and explicit `null`s; the UTC default date; the release 4 allocation walk; the release 5 partial rules; the 9-field line object.
- **Files are LF-only with no BOM.** Edit with an editor tool, never a text-mode write that converts line endings. Before every commit, `git diff --stat` must equal `git diff --stat --ignore-cr-at-eol`.
- **Request:**
  - `originalLines` is optional: an array of 1 to 100 objects, each with a string `productId` and a string `quantity`. Anything else (`null`, `[]`, not an array, a bad element, 101 elements) is `400 INVALID_REQUEST`.
  - Present together with `orderTotal` is `400 INVALID_REQUEST`.
  - The `INVALID_REQUEST` message becomes, identically in C# and Rust:
    `Body must be a JSON object with a string customerId, exactly one of a string orderTotal or a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate, an optional boolean allowPartial (with lines only), and an optional originalLines array of the same shape as lines (with lines only).`
- **Validation order:** request shape; `lines` priced (`INVALID_QUANTITY`, `UNKNOWN_PRODUCT`, `INVALID_ORDER_TOTAL`); `originalLines` priced with the same function and codes; `asOfDate`; customer. An original-line error message is the language's existing line message with "line N" replaced by "original line N" (Delphi: prefix `Original line N: ` instead of `Line N: `). Messages are not compared by the checker.
- **Amounts** (only when `originalLines` was given; otherwise both `null`): `originalTotalCents` = the priced original total; `amendmentDeltaCents` = `orderTotalCents` − `originalTotalCents`.
- **Reduces** when all three hold, using each product's combined quantity (`pricedQuantity`): (1) every amended product's combined quantity ≤ its original combined quantity (absent from the original = 0); (2) some original product's amended combined quantity (absent from the amended = 0) < its original; (3) `orderTotalCents` ≤ `originalTotalCents`.
- **When it reduces:** `decision` approve, `reasonCode` `AMENDMENT_REDUCES_ORDER`, `shortfallCents` 0, `holdReasons` `[]`. All other fields exactly as the priced check gave them (overdue fields, lines, ship/back-order). Text: `Approved: the amendment only reduces the order, from {original} to {amended}.` followed, only when partial applies (release 5: `allowPartial` true, some line allocated > 0, some line short > 0), by ` {backorder} on back order.` No other sentence.
- **When it does not reduce:** the priced check's result unchanged, with one final sentence appended after a space: delta > 0 `The amendment adds {delta}.`; delta < 0 `The amendment takes off {-delta}.`; delta = 0 `The amendment leaves the total unchanged.`
- **Success body: 20 fields,** the 18 of release 5 in order (`backOrderTotalCents` 18th), then `originalTotalCents`, `amendmentDeltaCents` (integer or `null`).
- **Delphi command line:** `--data <p> --products <p> [--as-of <date>] [--allow-partial] <customerId> (<orderTotal> | --line <id> <qty> [--line ...] [--original-line <id> <qty> ...])`. Each `--original-line` takes the next two arguments verbatim; at most 100; every `--original-line` comes after the last `--line`. With a typed total, before a `--line`, or missing an argument it is a bad argument (exit 1). Original-line pricing errors exit 2.
- **Demo hook lines,** each occurring exactly once:
  - C# demo 1: `p.Status == PaymentStatus.Cleared`.
  - Rust demo 2: the `open.sort_by(...)` line in `rust/src/overdue.rs`.
  - Delphi demo 3: `if Quantity >= Breaks[I].MinQuantity then`.
  - C# demo 4: `var allocated = Math.Min(line.Quantity, left[line.ProductId]);`.
  - Rust demo 5: `let credit_cents = if partial { ship_total_cents } else { order_total_cents };`.
  - Delphi demo 6 (new), in `delphi/src/CreditRules.pas`: `Reduces := QuantitiesReduce and (Result.OrderTotalCents <= Result.OriginalTotalCents);`. The demo replaces it with `Reduces := QuantitiesReduce;`. `Reduces` and `QuantitiesReduce` are local Booleans of `CheckAmendedOrder`, and `Result.OrderTotalCents` / `Result.OriginalTotalCents` are set before the line, so the edited copy builds.
- **Ports:** C# 5101, Rust 5102, demo 1 5199, demo 2 5198, demo 4 5197, demo 5 5196. Demos 3 and 6 use no port.
- **Delphi form driving:** a driver may send only WM_SETTEXT, WM_GETTEXT, BM_CLICK, CB_SETCURSEL, and WM_COMMAND/CBN_SELCHANGE with the control ID masked to 16 bits, plus WM_CLOSE to its own process. Never LVM_* or CB_GETLBTEXT or any message carrying a pointer into the driver's memory. Read list contents from screenshots.
- **Git:**
  - Identity `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>`, already set. Branch `release-6-order-amendments`, already created.
  - Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
  - Nothing is pushed.
  - After Task 1, the shared cases fail against each language until its own task updates it. That is expected and not a gate. Unit tests and the self-test must pass at every commit.

### Shared amendment table (every language's unit tests, through the amended check)

C002 as of 2026-12-01 unless stated. Rows 1–12 are CC-88..CC-99 (the spec has their texts); the last four are unit-only.

| # | Customer | Original | Amended | Partial | orig / delta | decision, code, holdReasons, shortfall | reasonText |
|---|---|---|---|---|---|---|---|
| 1 | C002 | P001:"30" | P001:"20" | | 31500 / -10500 | approve, AMENDMENT_REDUCES_ORDER, `[]`, 0 | `Approved: the amendment only reduces the order, from $315.00 to $210.00.` |
| 2 | C002 | P001:"20" | P001:"30" | | 21000 / 10500 | approve, WITHIN_AVAILABLE_CREDIT, `[]`, 0 | `Approved: order is within available credit of $3,000.00. The amendment adds $105.00.` |
| 3 | C002 | P001:"55" | P001:"48" | | 49500 / 900 | approve, WITHIN_AVAILABLE_CREDIT, `[]`, 0 | `Approved: order is within available credit of $3,000.00. The amendment adds $9.00.` |
| 4 | C002 | P005:"1", P002:"26" | P005:"1", P002:"24" | | 552000 / 12800 | hold, EXCEEDS_AVAILABLE_CREDIT, `[EXCEEDS_AVAILABLE_CREDIT]`, 264800 | `Held: order exceeds available credit of $3,000.00 by $2,648.00. The amendment adds $128.00.` |
| 5 | C002 | P005:"2" | P005:"1" | | 1000000 / -500000 | approve, AMENDMENT_REDUCES_ORDER, `[]`, 0 | `Approved: the amendment only reduces the order, from $10,000.00 to $5,000.00.` |
| 6 | C006, 2027-01-15 | P001:"30" | P001:"20" | | 31500 / -10500 | approve, AMENDMENT_REDUCES_ORDER, `[]`, 0 (overdue 120000, INV-6001, 64) | `Approved: the amendment only reduces the order, from $315.00 to $210.00.` |
| 7 | C006, 2027-01-15 | P001:"20" | P001:"30" | | 21000 / 10500 | hold, OVERDUE_INVOICE, `[OVERDUE_INVOICE, EXCEEDS_AVAILABLE_CREDIT]`, 51500 | `Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $515.00. The amendment adds $105.00.` |
| 8 | C002 | P002:"4" | P003:"3" | | 11400 / -5403 | approve, WITHIN_AVAILABLE_CREDIT, `[]`, 0 | `Approved: order is within available credit of $3,000.00. The amendment takes off $54.03.` |
| 9 | C002 | P001:"20" | P001:"20" | | 21000 / 0 | approve, WITHIN_AVAILABLE_CREDIT, `[]`, 0 | `Approved: order is within available credit of $3,000.00. The amendment leaves the total unchanged.` |
| 10 | C002 | P001:"20", P003:"5" | P001:"20" | | 30995 / -9995 | approve, AMENDMENT_REDUCES_ORDER, `[]`, 0 | `Approved: the amendment only reduces the order, from $309.95 to $210.00.` |
| 11 | C002 | P001:"16", P001:"14" | P001:"27" | | 31500 / -3150 | approve, AMENDMENT_REDUCES_ORDER, `[]`, 0 | `Approved: the amendment only reduces the order, from $315.00 to $283.50.` |
| 12 | C002 | P001:"70" | P001:"61" | on | 63000 / -8100 (ship 54000, back 900) | approve, AMENDMENT_REDUCES_ORDER, `[]`, 0 | `Approved: the amendment only reduces the order, from $630.00 to $549.00. $9.00 on back order.` |
| 13 | C002 | P001:"70" | P001:"61" | off | 63000 / -8100 (ship/back null; line 60/1) | approve, AMENDMENT_REDUCES_ORDER, `[]`, 0 | `Approved: the amendment only reduces the order, from $630.00 to $549.00.` |
| 14 | C002 | P001:"30" | P001:"12", P001:"8" | | 31500 / -10500 | approve, AMENDMENT_REDUCES_ORDER, `[]`, 0 | `Approved: the amendment only reduces the order, from $315.00 to $210.00.` |
| 15 | C001 | P005:"1" | P005:"1", P003:"5" | | 500000 / 9995 | hold, EXCEEDS_AVAILABLE_CREDIT, `[EXCEEDS_AVAILABLE_CREDIT]`, 259995 | `Held: order exceeds available credit of $2,500.00 by $2,599.95. $700.00 in pending payments not yet counted. The amendment adds $99.95.` |
| 16 | C001 | P005:"2" | P005:"1" | | 1000000 / -500000 | approve, AMENDMENT_REDUCES_ORDER, `[]`, 0 | `Approved: the amendment only reduces the order, from $10,000.00 to $5,000.00.` |

C001 as of 2026-12-01 has available credit 250000, pending 70000 and nothing overdue. A check without original lines (`CheckCredit`/`Check`/`check_credit` and the plain priced check) always gives `null` for both new fields.

## Review Focus

1. **A dropped product is a cut; a new product is an addition, even when the total falls.** Pinned by rows 10 and 8 (CC-97, CC-95).
2. **Combined quantities on both sides:** a split original or a split amended product is judged as its sum. Pinned by rows 11 and 14.
3. **A reduction reports facts but holds nothing:** overdue fields, short lines and ship/back-order still appear, pending never adds a sentence. Pinned by rows 6, 12, 13 and 16.
4. **`originalLines` that is `null`, `[]`, malformed, 101 long, or given with a typed total** must be `400 INVALID_REQUEST` in both APIs, and `--original-line` with a typed total or before `--line` exit 1 in the Delphi command line. Pinned by API tests in Tasks 6 and 8 and the CLI hand check in Task 2 (automated in Task 10).
5. **The screens:** Start amendment disabled with no lines; changing the customer cancels the amendment; starting or cancelling clears the result; the result line hidden when the amounts are `null`. Pinned in Tasks 4 and 9.

---

### Task 1: 102 cases, checker forwarding, fake CLI, self-test, demo 6 expectation

**Files:**
- Modify: `spec/credit-check-cases.json`, `scripts/check.ps1`, `scripts/tests/fake-cli.ps1`, `scripts/tests/test-check.ps1`, `docs/superpowers/specs/2026-12-03-partial-fulfilment-design.md` (append an "Amendments" section only).
- Create: `spec/demo-quantities-only-reduction-expected.json`.

**Interfaces:**
- Produces: the cases every later task is checked against. A case's `request` may now hold `"originalLines": [...]`.

- [ ] **Step 1: Amend and extend `spec/credit-check-cases.json`.**
  - Append the spec's fifth `amendments` entry, verbatim.
  - Every existing 200 body gains `"originalTotalCents": null, "amendmentDeltaCents": null` after `backOrderTotalCents`. Change nothing else.
  - Append CC-88..CC-102 from the spec's tables. In `request`, `originalLines` goes after `lines` (after `allowPartial` when present), before `asOfDate`. Every 200 body has all 20 fields in order and every line 9 (allocated = quantity, short 0, except CC-99). Error cases without a customer or date in the table use C002 and 2026-12-01; they use the existing error shape.
- [ ] **Step 2: Validate the arithmetic** with a throwaway scratchpad script (not committed): line totals, totals, deltas, allocation, the "reduces" test, shortfall. Expected: no differences from the spec.
- [ ] **Step 3: Create `spec/demo-quantities-only-reduction-expected.json`,** same shape as the other demo files, target `delphi`, 7 entries: CC-90 `reasonCode`, `reasonText`; CC-91 `decision`, `reasonCode`, `reasonText`, `shortfallCents`, `holdReasons`.
- [ ] **Step 4: `scripts/check.ps1` forwards the original lines.**
  - API: when the case request has `originalLines`, add it to the body as given.
  - CLI: add `--original-line <productId> <quantity>` for each, after the `--line` arguments.
- [ ] **Step 5: `scripts/tests/fake-cli.ps1` learns the option.** Take `--original-line` pairs (not positional). A case matches only when its `request.originalLines` equals the passed pairs, in order, and a case without them matches only when none were passed, on top of the existing matching. Update its header comment.
- [ ] **Step 6: Update `scripts/tests/test-check.ps1`.**
  - The clean full run expects `delphi: 102/102 passed`.
  - The type guard covers 67 success bodies, each with exactly 20 fields.
  - `originalTotalCents` and `amendmentDeltaCents` join the named exception to the `*Cents` integer rule: integer or `null`.
  - Add one assertion that a subset run of `CC-88` alone passes (it only matches with the original line passed through).
  - Keep every existing mutation.
- [ ] **Step 7: Append the dated Amendments section to the release 5 design:** 3 December 2026, every 200 body gained the two null fields, pointer to the release 6 design.
- [ ] **Step 8: Run the self-test and all three unit suites.**
  - `pwsh scripts/tests/test-check.ps1`
  - `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe`
  - `dotnet test csharp`
  - `cargo test --manifest-path rust/Cargo.toml --locked`

  Expected: all pass.
- [ ] **Step 9: Commit** `spec scripts docs/superpowers/specs/2026-12-03-partial-fulfilment-design.md` with the message "Add the release 6 amendment cases and forward originalLines".

---

### Task 2: Delphi rules, JSON and command line (CLI passes 102/102; demo 3 unchanged)

**Files:**
- Modify: `delphi/src/CreditRules.pas`, `delphi/src/CreditCheckJson.pas`, `delphi/CreditCheckCli.dpr`, `delphi/tests/CreditRulesTestCases.pas`.

**Interfaces:**
- Produces:
  - `TCreditCheckResult` gains, after `BackOrderTotalCents`: `HasAmendment: Boolean; OriginalTotalCents, AmendmentDeltaCents: Int64;`. `CheckWithStock` leaves `HasAmendment` False.
  - `function CheckAmendedOrder(const Customer: TCustomer; const Products: TArray<TProduct>; const Priced, OriginalPriced: TPricingResult; const AsOf: TIsoDate; AllowPartial: Boolean = False): TCreditCheckResult;` It calls `CheckPricedOrder` unchanged, then applies the Global Constraints, with the demo 6 hook line exactly once.
  - JSON writes `"originalTotalCents"` and `"amendmentDeltaCents"` after `"backOrderTotalCents"`, `null` when `HasAmendment` is False.

- [ ] **Step 1: Write the failing tests** (a new `TAmendmentTests` fixture): every row of the shared amendment table through `CheckAmendedOrder` (orig, delta, decision, reasonCode, holdReasons, shortfall, reasonText, and for rows 6, 12, 13 the overdue / ship / line fields); a JSON test asserting the 20 keys in order for an amendment result. Move the existing body-end tests to the 20-field body: `TPartialTests.TypedTotalLeavesAmountsNull`, `TPartialTests.JsonHasEighteenKeysInOrder` (rename `…Twenty…`), `TPartialTests.JsonAmountsNullWhenNotPartial`.
- [ ] **Step 2: Build the tests and see them fail.** `pwsh scripts/build-delphi.ps1 -Project tests`. Expected: compile errors (unknown identifiers).
- [ ] **Step 3: Implement** per the Interfaces block. "Partial applies" for the back-order sentence is read from the result's lines (`AllowPartial`, some `AllocatedQuantity` > 0, some `ShortQuantity` > 0). Do not touch `PricingRules.pas` (demo 3's hook).
- [ ] **Step 4: Run the unit tests.** `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe`. Expected: all pass (156 existing plus the new ones).
- [ ] **Step 5: Command line.** `TCliRequest` gains `OriginalLines: TArray<TOrderLineInput>`. `TryParseArguments` accepts `--original-line` per Global Constraints. `Run` prices the original lines after the lines (errors via the existing output with the `Original line N: ` prefix, exit 2) and calls `CheckAmendedOrder` when there are any. Update the usage comment and text. Check by hand: `delphi/bin/CreditCheckCli.exe --data data/customers.json --products data/products.json C002 2500 --original-line P001 1` exits 1, and `… C002 --original-line P001 1 --line P001 1` exits 1.
- [ ] **Step 6: Run the shared cases and demo 3.** `pwsh scripts/build-delphi.ps1; pwsh scripts/check.ps1 -Target delphi` → `delphi: 102/102 passed`. Then `pwsh scripts/demo-break-off-by-one-bug.ps1` → passes with its unchanged set.
- [ ] **Step 7: Commit** with the message "Check order amendments in Delphi".

---

### Task 3: Demo 6, a reduction judged on quantities only (Delphi)

**Files:**
- Create: `scripts/demo-quantities-only-reduction-bug.ps1`.

**Interfaces:**
- Consumes: the hook line from Task 2 and `spec/demo-quantities-only-reduction-expected.json` from Task 1.

- [ ] **Step 1: Write the script by copying the shape of `scripts/demo-break-off-by-one-bug.ps1`.** It edits the copy's `src/CreditRules.pas`: replace the demo 6 hook line with `Reduces := QuantitiesReduce;`; stop unless the original occurs exactly once. Headline case CC-91. Compare against the new expectation file. The `finally` deletes the copy.
- [ ] **Step 2: Run it.** `pwsh scripts/demo-quantities-only-reduction-bug.ps1` → `delphi: 100/102 passed` and `Demo passed: exactly the expected 2 cases failed`. `git status` shows no change under `delphi/`.
- [ ] **Step 3: Commit** with the message "Add demo 6: a reduction judged on quantities only".

---

### Task 4: Delphi form: Start/Cancel amendment and the amendment line

**Files:**
- Modify: `delphi/src/MainForm.pas`, `delphi/src/MainForm.dfm`.

**Interfaces:**
- Consumes: Task 2's `CheckAmendedOrder` and the three new result fields.

- [ ] **Step 1: Add `btnAmend: TButton`** (caption `Start amendment`, beside the line buttons) and `lblAmending: TLabel` (blank at start). Fields `FAmending: Boolean; FOriginalLines: TArray<TOrderLineInput>;`. Clicking it while not amending copies the current lines (product id and quantity text as typed) into `FOriginalLines`, sets `lblAmending` to `Amending an order of N lines` (`1 line` in the singular), and sets the caption to `Cancel amendment`. Clicking it while amending clears both and restores the caption. Either way it calls `ClearResult`. It is enabled while amending, or while not amending and `lvLines` has at least one line. `cbCustomerChange` cancels the amendment.
- [ ] **Step 2: Add `lblAmendment: TLabel`** under `lblShipment`. After Check, when `HasAmendment`, it reads `Original {original} · Change {change}` where `{change}` is `+` then `FormatMoney(delta)` for delta > 0, `FormatMoney(delta)` for delta < 0 (already `-$…`), and `$0.00` for 0; otherwise blank. `ClearResult` blanks it. Grow `ClientHeight` to fit.
- [ ] **Step 3: Pass the original lines.** `btnCheckClick` prices `FOriginalLines` and calls `CheckAmendedOrder` when amending a lines order (pricing errors show as the existing line errors do, with "Original line N").
- [ ] **Step 4: Build and drive the form,** under the driver rule in Global Constraints.
  - C002, add P005 × 2, Start amendment, remove the line, add P005 × 1, Check. Expected: APPROVE, `Original $10,000.00 · Change -$5,000.00`, and the CC-92 text. Save `docs/screenshots/delphi-amendment.png`.
  - Cancel amendment: the result clears and the label blanks. Check again: HOLD (exceeds by $2,000.00), amendment line blank.
- [ ] **Step 5: Commit** with the message "Add order amendments to the Delphi form".

---

### Task 5: C# core: amended check

**Files:**
- Modify: `csharp/src/WholesaleOrderDesk.Core/Models.cs`, `CreditRules.cs`, `csharp/tests/WholesaleOrderDesk.Tests/CreditRulesTests.cs`, `csharp/tests/WholesaleOrderDesk.Tests/ApiTests.cs` (shape tests only).

**Interfaces:**
- Produces:
  - `CreditCheckResult` gains `long? OriginalTotalCents, long? AmendmentDeltaCents` as its last two positional parameters; existing construction passes `null, null`.
  - `CreditRules.CheckAmendedOrder(Customer c, IReadOnlyList<Product> catalogue, PricingResult priced, PricingResult original, DateOnly asOf, bool allowPartial = false)`, built on `CheckPricedOrder` with `with`.

- [ ] **Step 1: Write the failing tests:** every row of the shared amendment table; `Check` and `CheckPricedOrder` give nulls; `ResultSerializesEighteenCamelCaseKeysWithExplicitNulls` becomes `…Twenty…` with the two new keys last. In `ApiTests.cs`, `OverdueAndOverLimitGivesEighteenFieldsAndBothReasons`, `ApproveWritesExplicitNullOldestOverdueInvoice` and `LinesOrderGivesEighteenFieldsAndNineFieldLines` move to 20 fields (rename `Eighteen` → `Twenty`), and `AllowPartialTrueShipsWhatIsInStock` / `AllowPartialFalseGivesNullsAndTheWholeOrderText` expect the body to end with the two `null`s.
- [ ] **Step 2: Run and see them fail.** `dotnet test csharp`.
- [ ] **Step 3: Implement** per the Interfaces block and Global Constraints. Do not touch `StockRules.cs` (demo 4's hook) or the cleared-payments filter (demo 1's hook).
- [ ] **Step 4: Run.** `dotnet test csharp`. Expected: all pass.
- [ ] **Step 5: Commit** with the message "Check order amendments in the C# core".

---

### Task 6: C# API parses originalLines; parity 102/102; demos 1 and 4

**Files:**
- Modify: `csharp/src/WholesaleOrderDesk.Api/CreditCheckEndpoints.cs`, `csharp/tests/WholesaleOrderDesk.Tests/ApiTests.cs`.

**Interfaces:**
- Consumes: Task 5's `CheckAmendedOrder`.
- Produces: `CheckRequest` gains `IReadOnlyList<OrderLineInput>? OriginalLines`.

- [ ] **Step 1: Write the API tests.**
  - A raw-JSON CC-92 request ends `"originalTotalCents":1000000,"amendmentDeltaCents":-500000}` with the CC-92 text.
  - `400 INVALID_REQUEST` with the new message for `originalLines`: `null`, `[]`, `"P001"`, `[{"productId":"P001"}]`, 101 elements, and a valid array with `orderTotal`.
  - `originalLines` `[{"productId":"P001","quantity":"0"}]` → `400 INVALID_QUANTITY` whose message contains `original line 1`; with `lines` P001 `"0"` too → the lines error (message without `original`).
  - `AllowPartialThatIsNotABooleanIsInvalidRequest` and `AllowPartialWithOrderTotalIsInvalidRequest` pass with the new message (they use `InvalidRequestMessage`).
- [ ] **Step 2: Run and see them fail.** `dotnet test csharp`.
- [ ] **Step 3: Implement** in `TryReadRequest` and the handler: parse and shape-check `originalLines`; price it after the lines; pass both to `CheckAmendedOrder` when present. Replace `InvalidRequestMessage`.
- [ ] **Step 4: Run.** `dotnet test csharp`. Expected: all pass.
- [ ] **Step 5: Parity.** Start the API on 5101 (as `check-all.ps1` does) and run `pwsh scripts/check.ps1 -Target csharp -CSharpUrl http://localhost:5101` → `csharp: 102/102 passed`. Stop only the process you started.
- [ ] **Step 6: Demos.** `pwsh scripts/demo-pending-bug.ps1` → `exactly the expected 13 cases failed`. `pwsh scripts/demo-full-stock-per-line-bug.ps1` → `exactly the expected 4 cases failed`.
- [ ] **Step 7: Commit** with the message "Accept originalLines in the C# API".

---

### Task 7: Rust library: amended check

**Files:**
- Modify: `rust/src/rules.rs`, `rust/tests/api.rs` (shape tests only).

**Interfaces:**
- Produces:
  - `CreditCheckResult` gains `pub original_total_cents: Option<i64>, pub amendment_delta_cents: Option<i64>` after `back_order_total_cents`; existing construction sets `None`.
  - `pub fn check_amended_order(c: &Customer, products: &[Product], order: PricedOrder, original: PricedOrder, as_of: &IsoDate, allow_partial: bool) -> CreditCheckResult`, built on `check_priced_order`.

- [ ] **Step 1: Write the failing tests** in `rules.rs`'s test module: every row of the shared amendment table; `check_credit` and `check_priced_order` give `None`s; `result_serializes_exactly_the_eighteen_contract_fields` becomes `…twenty…` with the two keys last and `null` (check order on the raw serialized text); `cc48_lines_push_over_available` counts 20. In `rust/tests/api.rs`, `overdue_and_over_limit_gives_eighteen_fields_and_both_reasons` (rename `twenty`), `approve_writes_explicit_null_oldest_overdue_invoice` and `cc46_two_lines_over_http` count 20, and `cc79_allow_partial_true_ships_what_is_in_stock` expects the body to end with the two `null`s.
- [ ] **Step 2: Run and see them fail.** `cargo test --manifest-path rust/Cargo.toml --locked`.
- [ ] **Step 3: Implement.** Do not touch `overdue.rs` (demo 2's hook) or the demo 5 line.
- [ ] **Step 4: Run.** `cargo test --manifest-path rust/Cargo.toml --locked`. Expected: all pass.
- [ ] **Step 5: Commit** with the message "Check order amendments in the Rust library".

---

### Task 8: Rust API parses originalLines; parity 102/102; demos 2 and 5

**Files:**
- Modify: `rust/src/api.rs`, `rust/tests/api.rs`.

- [ ] **Step 1: Write the API tests:** the same tests as Task 6 Step 1 (CC-92 body end, six `INVALID_REQUEST` cases, the original-line `INVALID_QUANTITY` message and lines-first order); `bad_allow_partial_is_invalid_request` uses the new message (`NEW_INVALID_MESSAGE`).
- [ ] **Step 2: Run and see them fail.**
- [ ] **Step 3: Implement** in `create_credit_check`: validate `originalLines` per Global Constraints, price after the lines (original-line messages per Global Constraints), call `check_amended_order` when present; replace the message.
- [ ] **Step 4: Run tests and parity.** `cargo test --manifest-path rust/Cargo.toml --locked`; start the API on 5102; `pwsh scripts/check.ps1 -Target rust -RustUrl http://localhost:5102` → `rust: 102/102 passed`.
- [ ] **Step 5: Demos.** `pwsh scripts/demo-newest-first-bug.ps1` → `exactly the expected 5 cases failed`; `pwsh scripts/demo-whole-order-credit-bug.ps1` → `exactly the expected 3 cases failed`. `git diff --stat rust/Cargo.lock` is empty.
- [ ] **Step 6: Commit** with the message "Accept originalLines in the Rust API".

---

### Task 9: Browser page: Start/Cancel amendment and the amendment line

**Files:**
- Modify: `web/index.html`, `web/app.js`, `web/styles.css`.

- [ ] **Step 1: Add `#amend`** (button, `Start amendment` / `Cancel amendment`) and `#amending` (label) by the lines, with the same rules as Task 4 Step 1 (enable, snapshot of lines as typed, singular/plural, clears the result, changing customer cancels). The request carries `originalLines` only while amending a lines order.
- [ ] **Step 2: Add `#amendment`** under `#shipment`: `Original {original} · Change {change}` (sign as in Task 4 Step 2) when both fields are not `null`, hidden otherwise. Export `formatAmendment(d)` beside `formatShipment` for the Node check. The page never computes the amounts.
- [ ] **Step 3: Layout.** At desktop width nothing wraps awkwardly; at 375px nothing scrolls sideways (the existing `.lines-wrap` scroll excepted).
- [ ] **Step 4: Browser check against both backends:** the Task 4 scenario (CC-92: APPROVE, the amendment line and the CC-92 text; Cancel clears; re-check holds with no amendment line). Save the C# CC-92 screenshot as `docs/screenshots/web-amendment.jpg`.
- [ ] **Step 5: Commit** with the message "Add order amendments to the browser page".

---

### Task 10: check-all runs demo 6 and the CLI step; README release 6

**Files:**
- Modify: `scripts/check-all.ps1`, `README.md`.

- [ ] **Step 1: `check-all.ps1`:** a step `'Delphi CLI rejects --original-line with a typed total'` after the `--allow-partial` step, the same shape (`C002 2500 --original-line P001 1`, exit 1 expected); run demo 6 after demo 5 (`'Demo 6: a reduction judged on quantities only (Delphi)'`); header comment lists both and all six demos.
- [ ] **Step 2: Run everything.** `pwsh scripts/check-all.ps1`. Expected: exit 0; 102/102 for Delphi, C# and Rust; all six demos pass; the self-test and all three unit suites pass. Record the exact counts it prints.
- [ ] **Step 3: README.** Add a release 6 section in the style of release 5's:
  - **Scope:** the original order in the request; a pure reduction approved as it stands (and why: a cut only lowers exposure); anything else a fresh check with the amendment sentence; combined quantities; the total condition (losing a break); nothing stored, `originalLines` trusted.
  - **Changes:** the dated amendment (two null fields on every 200 body), 102 cases, `--original-line` and the request field, the new reason code.
  - **Demos:** demo 6 beside demos 1–5.
  - **Screenshots:** both amendment screenshots.
  - **Measured results:** dated 3 December 2026, from Step 2; release 5's figures labelled as history.
  - **Proof:** a "Not proven for release 6" line in the style of release 5's.
  - **Later releases:** remove order amendments from the list; saved orders (with the database) stays.
- [ ] **Step 4: Commit** with the message "Run demo 6 in check-all and document release 6".
