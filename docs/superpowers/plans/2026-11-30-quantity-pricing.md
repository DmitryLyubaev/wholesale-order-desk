# Release 3: Quantity Pricing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the Delphi, C# and Rust credit checks price an order from product lines with quantity breaks, with the shared cases extended to 66 and a third failure demo (Delphi), so all three apps still give identical answers.

**Architecture:**
- **Shared files first.** A product catalogue file, the amended and extended cases file, demo 3's expectation file, and a checker that sends lines and compares nested fields by path.
- **Each language, in turn,** gains a product loader and a separate pricing unit (quantity grammar, combined quantities, reached break, line and order totals). The existing credit check is called with the priced total, and the result carries the priced lines.
- **Each shell then exposes lines:** the CLI (`--products`, `--line`), the Delphi form, both APIs (`lines` in the request and response, `GET /api/products`) and the page.

**Tech Stack:** unchanged. Delphi 10.2 `dcc32` via `scripts/build-delphi.ps1`, .NET 10, Rust stable (GNU host, `--locked`, **no new crates**, `Cargo.lock` unchanged), plain HTML/JS, PowerShell 7.

**Spec:** `docs/superpowers/specs/2026-11-30-quantity-pricing-design.md` (commit `f36f7c6`). It builds on the release 1 and release 2 designs in the same folder. Its catalogue table, case tables, error codes, texts and demo 3 failure table are authoritative. Copy their values exactly; do not recompute.

## Global Constraints

- **Everything from releases 1 and 2 still holds:** integer cents in 64-bit integers, ASCII-only grammars, locale-free money text, exact case-sensitive checker comparison, explicit `null`s, the UTC default date (Ruling P1), validation before lookup.
- **Catalogue file** `data/products.json`: `{"products":[{"id","name","breaks":[{"minQuantity","unitPriceCents"}]}]}`. Load error when: `id` empty or duplicate; `name` empty; `breaks` missing or empty; first `minQuantity` ≠ 1; `minQuantity` not strictly increasing or above 9999; `unitPriceCents` not an integer from 1 to 99,999,999,999. Prices need not fall.
- **Quantity grammar:** `^[0-9]{1,4}$`, ASCII digits only, value 1–9999, leading zeros allowed. Never use a Unicode-aware digit test (`\d` in .NET, `char.IsDigit`, `char::is_numeric`).
- **Pricing:**
  - Combined quantity = sum of the quantities of every line for that product. Above 9999 is `INVALID_QUANTITY`.
  - Reached break: start at the first break, walk the rest in order, move to a break when combined quantity `>=` its `minQuantity`.
  - Line total = the line's own quantity × the reached break's price. Order total = sum of line totals; above 99,999,999,999 is `INVALID_ORDER_TOTAL`, checked after each multiplication and each addition.
- **Validation order:** request shape → order input (typed total grammar; or lines: per line in order, quantity grammar then product; then combined quantity; then total limit) → as-of date → customer.
- **Request:** exactly one of `orderTotal` (string) and `lines` (array of 1–100 objects, each with string `productId` and string `quantity`). Both, neither, `lines: null`, empty, more than 100, a non-object line, or a missing/non-string field is 400 `INVALID_REQUEST`. A key present with `null` counts as present.
- **Response (16 fields):** the release 2 fifteen, plus `lines`: `null` for a typed total, otherwise one object per request line in request order with exactly `productId`, `productName`, `quantity` (integer), `pricedQuantity` (integer, combined), `unitPriceCents`, `breakMinQuantity`, `lineTotalCents`. `orderTotalCents` is the computed total.
- **New error codes (400):** `INVALID_QUANTITY`, `UNKNOWN_PRODUCT`. Messages are free text naming the 1-based line number.
- **CLI:**
  - `CreditCheckCli.exe --data <customers.json> --products <products.json> [--as-of <YYYY-MM-DD>] <customerId> <orderTotal>`
  - `CreditCheckCli.exe --data <customers.json> --products <products.json> [--as-of <YYYY-MM-DD>] <customerId> --line <productId> <quantity> [--line ...]`
  - `--products` always required. Each `--line` consumes the next two arguments verbatim (`""` and `-1` are quantities). Exit 2 for every 400 code, 3 for not found, 1 for bad arguments (a total mixed with lines, a short `--line`, more than 100 lines) or a load error.
- **APIs find the catalogue** from a `--products <path>` option if given, otherwise `products.json` in the same folder as the customers file. A catalogue load error stops start-up, as a customers load error does. CI starts both APIs without options, so this default is what CI relies on.
- **`GET /api/products`:** the catalogue in file order, `[{"id","name","breaks":[{"minQuantity","unitPriceCents"}]}]`.
- **Screens:** never compute a price. The quantity error text on both screens is exactly `Enter a whole quantity from 1 to 9999. Lines for the same product must add up to 9999 or less.`
- **Demo hook lines,** each occurring exactly once:
  - C# (demo 1, unchanged): `p.Status == PaymentStatus.Cleared`, in `CreditRules.ClearedPaymentsCents`.
  - Rust (demo 2, unchanged): the `open.sort_by(...)` line in `rust/src/overdue.rs`.
  - Delphi (demo 3, new): `if Quantity >= Breaks[I].MinQuantity then`, in `delphi/src/PricingRules.pas`, inside `ReachedBreak`, where `Breaks` is a local copy of `Product.Breaks` and the loop starts at index 1 with the result initialised to `Breaks[0]`.
- **Ports:** C# 5101, Rust 5102, demo 1 5199, demo 2 5198. Demo 3 uses no port.
- **Git:** identity `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>`, already set. Branch `release-3-quantity-pricing`, already created; the design is commit `f36f7c6`. Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

### Shared quantity table (every language's unit tests)

| Valid input | Value |
|---|---|
| `"1"` | 1 |
| `"9999"` | 9999 |
| `"010"` | 10 |
| `"0001"` | 1 |

**Invalid:** `"0"`, `"0000"`, `"-1"`, `"+1"`, `"1.5"`, `""`, `" 5"`, `"5 "`, `"10000"`, `"00001"`, `"1e3"`, `"１０"` (full-width), `"٣"` (Arabic-Indic three).

### Shared pricing table (every language's unit tests)

Catalogue = the spec's five products, built in code.

| Lines | Expected |
|---|---|
| P001:"9" | total 10800, line (1200, break 1, priced 9) |
| P001:"10" | total 10500, line (1050, break 10) |
| P001:"50" | total 45000, line (900, break 50) |
| P001:"6", P001:"6" | total 12600, both lines (1050, break 10, priced 12, line 6300) |
| P002:"3", P001:"2", P002:"2" | total 15900; lines 8100 / 2400 / 5400; P002 lines priced 5 at 2700 |
| P005:"9999" | total 4999500000 |
| P003:"9999", P003:"1" | `INVALID_QUANTITY`, line 2 (the line at which that product's running combined quantity first goes over 9999) |
| P999:"1", P001:"0" | `UNKNOWN_PRODUCT`, line 1 |
| P999:"abc" | `INVALID_QUANTITY`, line 1 |

**Total limit** (test catalogue: X = one break at 99,999,999,999; Y = one break at 1):
- X:"1" → total 99,999,999,999 (allowed).
- X:"1", Y:"1" → `INVALID_ORDER_TOTAL`.
- X:"2" → `INVALID_ORDER_TOTAL` (a single line over the limit).

### Shared catalogue loader table (every language's unit tests)

Each of these is a load error naming the product id (or index when the id is the problem): first break `minQuantity` 5; breaks `1, 10, 10`; `minQuantity` 10000; `unitPriceCents` 0; `unitPriceCents` 100000000000; `unitPriceCents` `"1200"` (a string); duplicate id; empty name; empty `breaks`; missing `breaks`. The real `data/products.json` loads as 5 products.

## Review Focus

1. **The same product on non-adjacent lines** must combine and keep line order. Pinned by CC-47 and the interleaved pricing row, in Tasks 2, 5 and 7.
2. **Non-ASCII or padded digits in a quantity** (`"１０"`, `"٣"`, `" 5"`) must be rejected everywhere. Pinned by CC-65, CC-66 and the shared quantity table.
3. **Totals past 32 bits and past the order limit** must neither wrap nor overflow. Pinned by CC-45 and the total-limit rows.
4. **Odd request shapes** (`"lines": null`, `[]`, 101 lines, both or neither of `orderTotal`/`lines`, `"quantity": 10` as a number) must be `INVALID_REQUEST`, not a crash or a 200. Pinned in the API tests of Tasks 6 and 8.
5. **A typed-total response must carry `"lines": null`** explicitly, not omit it. Pinned by the 38 amended cases and a raw-JSON API test in Tasks 6 and 8.

---

### Task 1: Catalogue, 66 cases, demo 3 expectations, checker support

**Files:**
- Create: `data/products.json`, `spec/demo-break-off-by-one-expected.json`
- Modify: `spec/credit-check-cases.json`, `scripts/check.ps1`, `scripts/tests/fake-cli.ps1`, `scripts/tests/test-check.ps1`, `docs/superpowers/specs/2026-11-29-overdue-hold-design.md` (append an "Amendments" section only)

**Interfaces:**
- Produces:
  - A case `request` holds either `orderTotal` or `lines: [{"productId","quantity"}]`, plus `customerId` and optional `asOfDate`.
  - `check.ps1` gains `-ProductsPath` (default `data/products.json`). It sends `lines` to the APIs instead of `orderTotal` when present. For the CLI it always passes `--products <path>`, then `--line <productId> <quantity>` per line (empty quantities included) or the total.
  - **Nested comparison:** arrays whose elements are objects are compared element by element and field by field, reported as `lines[<i>].<field>` using the same `expected …, actual …` / `missing field` / `unexpected field` wording as top-level fields. A count difference, or `null` against an array, is reported once as `lines`. Arrays of plain values are compared and reported whole, as now. The `-ResultJson` shape is unchanged; nested failures carry the path in `field`.

- [ ] **Step 1: Write `data/products.json`**

The spec's five products, in order P001–P005, with exactly the catalogue table's names and breaks (prices in cents). UTF-8 without a BOM.

- [ ] **Step 2: Amend and extend `spec/credit-check-cases.json`**

- Append the spec's second `amendments` entry, verbatim.
- Add `"lines": null` to every 200 body in CC-01..CC-38. Change nothing else.
- Append CC-39..CC-66 from the spec's tables. Every 200 body has all 16 fields; C002 and C006 base values come from the spec. Every priced line has all 7 fields; `productName` from the catalogue table; `pricedQuantity` equals `quantity` unless the table shows otherwise. Error cases use the existing `{"status", "errorCode"}` shape.

- [ ] **Step 3: Write `spec/demo-break-off-by-one-expected.json`**

Exactly the spec's demo 3 table, target `delphi`, one entry per (case, field path), in table order. That is 34 entries: CC-41 4, CC-43 4, CC-47 7, CC-48 6, CC-49 9, CC-51 4. Same `{"failures":[{"target","case","field"}]}` shape as the other two.

- [ ] **Step 4: Append the dated Amendments section to the release 2 design**

Two or three lines: 30 November 2026, CC-01..CC-38 gained `"lines": null`, pointer to the release 3 design.

- [ ] **Step 5: Write the failing checker self-tests**

`fake-cli.ps1` accepts `--products <path>` and repeated `--line <id> <qty>`, and matches a case on (`customerId`, `orderTotal` or the exact ordered list of lines, `asOfDate` with omitted ≠ empty). New mutations, each on the named case:
- `FAKE_LINEPRICE=CC-46` adds 1 to `lines[1].unitPriceCents`. Expected line: `FAIL delphi CC-46 lines[1].unitPriceCents: expected 1050, actual 1051`.
- `FAKE_LINEEXTRA=CC-41` adds `surprise: 1` to `lines[0]`. Expected: a `lines[0].surprise` unexpected-field line.
- `FAKE_LINEDROP=CC-41` removes `lines[0].breakMinQuantity`. Expected: a `lines[0].breakMinQuantity` missing-field line.
- `FAKE_LINECOUNT=CC-47` drops the last line. Expected: one failure on field `lines`.

Clean runs use case subsets via `-CasesPath` (as release 2 did) so the whole self-test stays near a minute; include at least one lines case, one typed-total case and one error case with lines in the clean subset, plus one full 66-case clean run that expects `delphi: 66/66 passed`.

- [ ] **Step 6: Run to see them fail**

Run: `pwsh scripts/tests/test-check.ps1`
Expected: it throws (no `--products`/`--line` forwarding, no nested paths).

- [ ] **Step 7: Implement in `scripts/check.ps1`**

As in Interfaces. Keep the existing per-field ordering of failure lines (expected body's field order, nested fields in expected order).

- [ ] **Step 8: Run the self-test and all three unit suites**

Run:
- `pwsh scripts/tests/test-check.ps1`
- `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe`
- `dotnet test csharp`
- `cargo test --manifest-path rust/Cargo.toml --locked`

Expected: all pass. The shared cases against the real apps are **expected to fail** (missing `lines` field) until each language's task lands. Do not run them as a gate here.

- [ ] **Step 9: Commit**

```bash
git add data spec scripts docs/superpowers/specs/2026-11-29-overdue-hold-design.md
git commit -m "Add product catalogue and release 3 cases, and teach the checker order lines"
```

---

### Task 2: Delphi pricing unit, catalogue loader, priced check and CLI (CLI passes 66/66)

**Files:**
- Create: `delphi/src/PricingRules.pas`, `delphi/src/ProductData.pas`
- Modify: `delphi/src/CreditRules.pas` (result gains lines; `CheckPricedOrder`), `delphi/src/CreditCheckJson.pas` (`lines`), `delphi/CreditCheckCli.dpr` (new grammar), `delphi/WholesaleOrderDesk.dpr` and `delphi/tests/CreditRulesTests.dpr` (uses clauses), `delphi/src/MainForm.pas` (only if needed to keep compiling), `delphi/tests/CreditRulesTestCases.pas`

**Interfaces:**
- Produces:

```pascal
// PricingRules (depends on nothing but System units)
type
  TPriceBreak = record MinQuantity: Integer; UnitPriceCents: Int64; end;
  TProduct = record Id, Name: string; Breaks: TArray<TPriceBreak>; end;
  TOrderLineInput = record ProductId, QuantityText: string; end;
  TPricedLine = record
    ProductId, ProductName: string;
    Quantity, PricedQuantity, BreakMinQuantity: Integer;
    UnitPriceCents, LineTotalCents: Int64;
  end;
  TPricingError = (peNone, peInvalidQuantity, peUnknownProduct, peOrderTotalTooLarge);
  TPricingResult = record
    Error: TPricingError;
    ErrorLine: Integer;                 // 1-based; 0 when Error = peNone or peOrderTotalTooLarge
    Lines: TArray<TPricedLine>;
    OrderTotalCents: Int64;
  end;
function TryParseQuantity(const Text: string; out Quantity: Integer): Boolean;
function ReachedBreak(const Product: TProduct; Quantity: Integer): TPriceBreak;   // holds the demo 3 hook
function PriceOrder(const Products: TArray<TProduct>;
  const Lines: TArray<TOrderLineInput>): TPricingResult;
// ProductData
type EProductDataError = class(Exception);
function LoadProducts(const Path: string): TArray<TProduct>;
// CreditRules (changed): TCreditCheckResult gains HasLines: Boolean; Lines: TArray<TPricedLine>
function CheckPricedOrder(const Customer: TCustomer; const Priced: TPricingResult;
  const AsOf: TIsoDate): TCreditCheckResult;   // CheckCredit with Priced.OrderTotalCents, then HasLines/Lines set
```

- [ ] **Step 1: Write the failing DUnitX tests**

- `TQuantityTests`: every row of the shared quantity table.
- `TPricingTests`: every row of the shared pricing table, including the total-limit rows.
- `TProductLoaderTests`: every row of the shared catalogue loader table (write each bad catalogue to a temp file).
- `TCheckTests`: a CC-48 check through `PriceOrder` + `CheckPricedOrder` (C002 as in the spec, as of 2026-12-01): hold, shortfall 1999, exact text, three lines. A typed-total `CheckCredit` result has `HasLines = False`.
- JSON: `ResultToJson` of a typed-total result contains `"lines":null`; of CC-46 contains both lines with all 7 fields.

- [ ] **Step 2: Build the tests to see them fail**

Run: `pwsh scripts/build-delphi.ps1 -Project tests`
Expected: `F1026 File not found: 'PricingRules.pas'`.

- [ ] **Step 3: Implement**

- `TryParseQuantity` is a hand-written ASCII scan (`'0'..'9'` only), length 1–4, value ≥ 1.
- `PriceOrder` does the per-line walk (quantity, then product), then the combined check, then prices with `ReachedBreak`, checking the limit after every multiplication and addition (operands are bounded, so `Int64` cannot overflow before the check).
- `ReachedBreak` has the shape in the Global Constraints; the hook text must appear exactly once in the unit.
- `LoadProducts` mirrors `CustomerData`'s `Require…` helpers and error style.
- `CreditCheckCli.dpr` parses the new grammar positionally from `GetArguments`. Error mapping: `peInvalidQuantity` → `INVALID_QUANTITY`, `peUnknownProduct` → `UNKNOWN_PRODUCT`, `peOrderTotalTooLarge` → `INVALID_ORDER_TOTAL`, all exit 2. Validation order as in the Global Constraints.

- [ ] **Step 4: Run the tests, then the shared cases against the CLI**

Run: `pwsh scripts/build-delphi.ps1; delphi/bin/CreditRulesTests.exe; pwsh scripts/check.ps1 -Target delphi`
Expected: DUnitX 0 failures, then `delphi: 66/66 passed`.

- [ ] **Step 5: Commit**

```bash
git add delphi
git commit -m "Add Delphi quantity pricing with combined lines"
```

---

### Task 3: Demo 3, off by one at a price break (Delphi)

**Files:**
- Modify: `scripts/build-delphi.ps1` (optional `-Root <dir>`, default the repo root; `delphi\bin`, `delphi\dcu` and `delphi\src` resolve under it)
- Create: `scripts/demo-break-off-by-one-bug.ps1`

**Interfaces:**
- Consumes: the hook line from Task 2, `check.ps1 -CliPath -ResultJson`.
- Produces: `demo-break-off-by-one-bug.ps1` mirrors `demo-pending-bug.ps1`'s structure and safety:
  - It copies `delphi/` into a fresh scratch folder (robocopy, failing on exit ≥ 8).
  - It replaces `if Quantity >= Breaks[I].MinQuantity then` with `if Quantity > Breaks[I].MinQuantity then` in the copy's `src/PricingRules.pas`, and throws unless the original occurs exactly once.
  - It builds the CLI with `build-delphi.ps1 -Project cli -Root <scratch>`, runs `check.ps1 -Target delphi -CliPath <scratch exe> -ResultJson <file>`, and compares the failures with `spec/demo-break-off-by-one-expected.json` as a set of (target, case, field).
  - It prints CC-41's failures first. Its last line is `Demo passed: exactly the expected 6 cases failed`.
  - It deletes the scratch folder in a `finally`.

- [ ] **Step 1: Add `-Root` to `build-delphi.ps1`**

Run: `pwsh scripts/build-delphi.ps1`
Expected: still builds all three projects into `delphi\bin` (the default root is unchanged).

- [ ] **Step 2: Write the demo script and run it**

Run: `pwsh scripts/demo-break-off-by-one-bug.ps1`
Expected: the 34 expected failures are printed, then `Demo passed: exactly the expected 6 cases failed`, exit 0, and no scratch folder left behind.

- [ ] **Step 3: Prove it can fail**

Temporarily point the script at a copy of the expectation file with one entry removed (a `-ExpectedPath` parameter is fine). Expected: it reports the unexpected failure and exits non-zero. Do not commit the altered copy.

- [ ] **Step 4: Commit**

```bash
git add scripts
git commit -m "Add the off-by-one price break demo against Delphi"
```

---

### Task 4: Delphi form order lines

**Files:**
- Modify: `delphi/src/MainForm.pas`, `delphi/src/MainForm.dfm`

**Interfaces:**
- Consumes: `LoadProducts`, `PriceOrder`, `CheckPricedOrder`, `CheckCredit`, `FormatMoney` (Task 2).

- [ ] **Step 1: Add the lines controls**

- `cbProduct: TComboBox` (style `csDropDownList`), each item `P001 Crushed tomatoes, carton of 12`, with a label below showing that product's breaks as `$12.00 · 10+ $10.50 · 50+ $9.00` (formatting only, via `FormatMoney`).
- `edQuantity: TEdit`, `btnAddLine: TButton` (`Add`), `lvLines: TListView` (`vsReport`, columns Product, Qty, Priced as, Unit, Break, Line), `btnRemoveLine: TButton` (`Remove line`).
- Add appends a row with product and the quantity text exactly as typed; priced columns blank.
- While `lvLines` has rows, `edOrderTotal` is read-only. Removing the last row makes it editable and empty.
- Check with lines: build `TOrderLineInput`s, call `PriceOrder`. On `peInvalidQuantity` show the exact quantity text from the Global Constraints in `lblInputError`; on `peUnknownProduct` or `peOrderTotalTooLarge` show a plain message. On success call `CheckPricedOrder`, fill the priced columns (`Break` shows `{min}+`), put the computed total in `edOrderTotal` as plain `126.00`, and show the result as today.
- Adding or removing a line, changing the customer or changing As of clears the result and the priced columns.
- Products load from `products.json` next to the customers file; a load error is shown the same way a customers load error is.
- TabOrder: `cbCustomer` 0, `cbProduct` 1, `edQuantity` 2, `btnAddLine` 3, `lvLines` 4, `btnRemoveLine` 5, `edOrderTotal` 6, `dtAsOf` 7, `btnCheck` 8.

- [ ] **Step 2: Build and smoke-test**

Run: `pwsh scripts/build-delphi.ps1 -Project app`
Then launch, drive and capture as in release 2: select C002, add P001 qty 6 twice, Check, capture with `PrintWindow`. View the image and confirm both rows show priced as 12, $10.50, 10+, $63.00, the total box shows `126.00`, and APPROVE with the C002 text. Save it as `docs/screenshots/delphi-lines.png` only if verified; otherwise report it parked. Report which behaviours (read-only toggle, clearing, tab order) could only be code-reviewed.

- [ ] **Step 3: Commit**

```bash
git add delphi docs/screenshots
git commit -m "Add order lines to the Delphi credit check form"
```

---

### Task 5: C# core: catalogue, pricing, priced check

**Files:**
- Create: `csharp/src/WholesaleOrderDesk.Core/PricingRules.cs`, `csharp/src/WholesaleOrderDesk.Core/ProductStore.cs`
- Modify: `Models.cs` (new records; `CreditCheckResult` gains `Lines`), `CreditRules.cs` (`CheckPricedOrder`; `Check` returns `Lines = null`)
- Test: `csharp/tests/WholesaleOrderDesk.Tests/PricingRulesTests.cs`, `ProductStoreTests.cs`, plus a CC-48 test in `CreditRulesTests.cs`

**Interfaces:**
- Produces:

```csharp
public sealed record PriceBreak(int MinQuantity, long UnitPriceCents);
public sealed record Product(string Id, string Name, IReadOnlyList<PriceBreak> Breaks);
public sealed record OrderLineInput(string ProductId, string Quantity);
public sealed record PricedLine(string ProductId, string ProductName, int Quantity, int PricedQuantity,
    long UnitPriceCents, int BreakMinQuantity, long LineTotalCents);
public enum PricingError { None, InvalidQuantity, UnknownProduct, OrderTotalTooLarge }
public sealed record PricingResult(PricingError Error, int ErrorLine,
    IReadOnlyList<PricedLine> Lines, long OrderTotalCents);
public sealed class ProductDataException(string message) : Exception(message);
public static class PricingRules {
    public static bool TryParseQuantity(string? text, out int quantity);   // ASCII '0'..'9' scan, no \d, no culture
    public static PriceBreak ReachedBreak(Product p, int quantity);
    public static PricingResult Price(IReadOnlyList<Product> catalogue, IReadOnlyList<OrderLineInput> lines);
}
public static class ProductStore { public static IReadOnlyList<Product> Load(string path); }
// CreditCheckResult(...release 2 fifteen..., IReadOnlyList<PricedLine>? Lines)   (last member)
public static CreditCheckResult CreditRules.CheckPricedOrder(Customer c, PricingResult priced, DateOnly asOf);
```

- [ ] **Step 1: Write the failing tests**

Theories over the shared quantity, pricing and catalogue loader tables; the CC-48 check and a typed-total `Check` with `Lines == null`.

- [ ] **Step 2: Run them to see them fail**

Run: `dotnet test csharp`
Expected: compile errors for the missing types.

- [ ] **Step 3: Implement**

Use `checked` arithmetic or explicit bound checks so the limit is enforced before any overflow. `ProductStore.Load` reads with `JsonDocument` and checks every catalogue rule, including `unitPriceCents` being a JSON integer (not a string or a fraction). If the API no longer compiles because of the new record member, make the minimal fix in `CreditCheckEndpoints.cs` here (pass through `Check`, which returns `Lines = null`).

- [ ] **Step 4: Run the tests to see them pass**

Run: `dotnet test csharp`
Expected: `Passed!`, 0 warnings.

- [ ] **Step 5: Commit**

```bash
git add csharp
git commit -m "Add C# quantity pricing with combined lines"
```

---

### Task 6: C# API lines and products, parity run, demo 1 unchanged

**Files:**
- Modify: `csharp/src/WholesaleOrderDesk.Api/Program.cs` (`--products` option, catalogue load), `csharp/src/WholesaleOrderDesk.Api/CreditCheckEndpoints.cs`, `csharp/tests/WholesaleOrderDesk.Tests/ApiTests.cs`, `scripts/demo-pending-bug.ps1` (only if it must pass `--products`)

**Interfaces:**
- Consumes: Task 5.
- Produces: the release 3 contract on :5101; `CreditCheckEndpoints.Map(app, customers, products)`.

- [ ] **Step 1: Write the failing API tests**

- CC-46 over HTTP: 200 with exactly 16 fields, two lines with exactly 7 fields each, `orderTotalCents` 12600.
- CC-01 over HTTP: raw JSON contains `"lines":null`.
- `GET /api/products`: 5 products, P001's breaks exactly as in the catalogue.
- `INVALID_REQUEST` for each of: both `orderTotal` and `lines`; neither; `"lines": null`; `"lines": []`; 101 lines; `"lines": "x"`; a line that is a string; `"quantity": 10`; a line missing `productId`; `"orderTotal": null` with valid lines.
- 100 valid lines (P003 `"1"` each) → 200 with 100 lines and `pricedQuantity` 100.
- CC-61 and CC-63 over HTTP (validation order).
- A catalogue load error stops start-up: point `--products` at a bad file and assert the factory fails.

- [ ] **Step 2: Run them to see them fail**

Run: `dotnet test csharp`
Expected: the new tests fail.

- [ ] **Step 3: Implement**

`TryReadRequest` returns either a total or a list of `OrderLineInput`, applying every shape rule above. Validation order and error mapping as in the Global Constraints. Update the `INVALID_REQUEST` message to mention `lines`. Serialization writes the `null` (no `WhenWritingNull`).

- [ ] **Step 4: Run the tests, the shared cases and demo 1**

Run `dotnet test csharp`. Start the API in the background and run `pwsh scripts/check.ps1 -Target csharp -WaitSeconds 120`; stop the API. Then `pwsh scripts/demo-pending-bug.ps1`.
Expected: `Passed!`, `csharp: 66/66 passed`, then `Demo passed: exactly the expected 13 cases failed`.

- [ ] **Step 5: Commit**

```bash
git add csharp scripts
git commit -m "Add order lines and the product list to the C# API"
```

---

### Task 7: Rust library: catalogue, pricing, priced check

**Files:**
- Create: `rust/src/pricing.rs`
- Modify: `rust/src/lib.rs`, `rust/src/rules.rs` (`lines` in the result; `check_priced_order`), `rust/src/data.rs` (`load_products`)

**Interfaces:**
- Produces:

```rust
// pricing (Serialize with camelCase on PriceBreak, Product and PricedLine)
pub struct PriceBreak { pub min_quantity: u32, pub unit_price_cents: i64 }
pub struct Product { pub id: String, pub name: String, pub breaks: Vec<PriceBreak> }
pub struct OrderLineInput { pub product_id: String, pub quantity: String }
pub struct PricedLine { pub product_id: String, pub product_name: String, pub quantity: u32,
    pub priced_quantity: u32, pub unit_price_cents: i64, pub break_min_quantity: u32, pub line_total_cents: i64 }
pub struct PricedOrder { pub lines: Vec<PricedLine>, pub order_total_cents: i64 }
pub enum PricingError { InvalidQuantity { line: usize }, UnknownProduct { line: usize }, OrderTotalTooLarge }
pub fn parse_quantity(text: &str) -> Option<u32>;                   // b'0'..=b'9' only
pub fn reached_break(p: &Product, quantity: u32) -> &PriceBreak;
pub fn price_order(catalogue: &[Product], lines: &[OrderLineInput]) -> Result<PricedOrder, PricingError>;
// data
pub fn load_products(path: &Path) -> Result<Vec<Product>, String>;
// rules (changed): CreditCheckResult gains `lines: Option<Vec<PricedLine>>` (serialized, null when None)
pub fn check_priced_order(c: &Customer, order: PricedOrder, as_of: &IsoDate) -> CreditCheckResult;
```

- [ ] **Step 1: Write the failing tests**

Table tests over the shared quantity, pricing and catalogue loader tables; CC-48 through `price_order` + `check_priced_order`; update the serialization key-set test to the exact 16 keys, and add a priced-line key-set test (exactly 7).

- [ ] **Step 2: Run them to see them fail**

Run: `cargo test --manifest-path rust/Cargo.toml --locked`
Expected: compile errors.

- [ ] **Step 3: Implement**

Use `checked_mul` / `checked_add` plus the limit check. `load_products` validates every catalogue rule (a `unitPriceCents` string or fraction is a load error). No new crates; `Cargo.lock` unchanged. If `api.rs` stops compiling, make the minimal fix here.

- [ ] **Step 4: Run the tests to see them pass**

Run: `cargo test --manifest-path rust/Cargo.toml --locked`
Expected: `test result: ok`, 0 warnings.

- [ ] **Step 5: Commit**

```bash
git add rust
git commit -m "Add Rust quantity pricing with combined lines"
```

---

### Task 8: Rust API lines and products, full parity run, demo 2 unchanged

**Files:**
- Modify: `rust/src/main.rs` (`--products` option, catalogue load), `rust/src/api.rs` (`router(customers, products, web_dir)`), `rust/tests/api.rs`, `scripts/demo-newest-first-bug.ps1` (only if it must pass `--products`)

**Interfaces:**
- Consumes: Task 7.
- Produces: the release 3 contract on :5102.

- [ ] **Step 1: Write the failing API tests**

Mirror Task 6, Step 1 exactly (start-up failure: `load_products` on a bad file returns `Err`, and `main` exits non-zero on it).

- [ ] **Step 2: Run them to see them fail**

Run: `cargo test --manifest-path rust/Cargo.toml --locked --test api`
Expected: the new tests fail.

- [ ] **Step 3: Implement**

Parse the body as `serde_json::Value` (as the release 2 handler does) and apply the same shape rules, validation order and error mapping as C#.

- [ ] **Step 4: Run the tests, the shared cases, demo 2 and the full parity run**

Run `cargo test --locked`. Start the Rust API and run `pwsh scripts/check.ps1 -Target rust -WaitSeconds 120`; stop it. Run `pwsh scripts/demo-newest-first-bug.ps1`. Then build Delphi, start both APIs, run `pwsh scripts/check.ps1 -Target all -WaitSeconds 120`, and stop the APIs.
Expected:
- `rust: 66/66 passed`
- `Demo passed: exactly the expected 5 cases failed`
- `delphi: 66/66 passed`, `csharp: 66/66 passed`, `rust: 66/66 passed`

- [ ] **Step 5: Commit**

```bash
git add rust scripts
git commit -m "Add order lines and the product list to the Rust API"
```

---

### Task 9: Browser page order lines

**Files:**
- Modify: `web/index.html`, `web/app.js`, `web/styles.css`

**Interfaces:**
- Consumes: `GET /api/products` and the release 3 `POST /api/credit-checks` on 5101 and 5102.

- [ ] **Step 1: Add the lines controls**

- A product `<select>` filled from `GET /api/products` (reloaded when the backend switch changes), with the breaks line below it (`$12.00 · 10+ $10.50 · 50+ $9.00`, formatting only), a quantity text input, an Add button, a lines table (Product, Qty, Priced as, Unit, Break, Line) with a Remove button per row.
- Same behaviour as the Delphi form: quantity sent exactly as typed; total box read-only while lines exist and emptied when the last line goes; priced columns and the total filled only from the response; any change to lines, customer, as-of date or backend clears the result.
- Send `lines` when there are lines, otherwise `orderTotal`, never both.
- 400 `INVALID_QUANTITY` shows the exact quantity text from the Global Constraints; 400 `UNKNOWN_PRODUCT` shows the server's message.
- The layout still fits a 375 px wide window without horizontal page scroll (the lines table may scroll inside its own box).

- [ ] **Step 2: Check it over HTTP**

Confirm the new files are served by both APIs. Leave the API processes stopped. The controller checks the page in a real browser (CC-46 on both backends, and CC-57's error text).

- [ ] **Step 3: Commit**

```bash
git add web
git commit -m "Add order lines to the browser page"
```

---

### Task 10: check-all runs demo 3; README release 3

**Files:**
- Modify: `scripts/check-all.ps1`, `README.md`

**Interfaces:**
- Consumes: every script above.

- [ ] **Step 1: Make `check-all.ps1` run demo 3**

After demos 1 and 2, run `demo-break-off-by-one-bug.ps1`. Any demo failing fails the script. The port checks are unchanged.

- [ ] **Step 2: Run it**

Run: `pwsh scripts/check-all.ps1`
Expected:
- `delphi: 66/66 passed`, `csharp: 66/66 passed`, `rust: 66/66 passed`
- all three `Demo passed` lines (13, 5 and 6 cases)
- exit code 0, and nothing left listening on 5101, 5102, 5198 or 5199

- [ ] **Step 3: Update `README.md`**

- Add the release 3 scope: the catalogue, whole-line break pricing, combined lines, `lines` in the contract, `GET /api/products`, the CLI's `--products` and `--line`, the typed total still accepted.
- Describe the 66 cases as defined in the cases file and mention the second dated amendment.
- Describe demo 3 next to demos 1 and 2.
- Add a dated measured-results line taken from Step 2's real output.
- Remove quantity pricing from "Later releases".
- Add `docs/screenshots/delphi-lines.png` and the web capture if they exist, replacing the release 2 pair only if the new pair is complete.

Keep the "defined vs measured" separation.

- [ ] **Step 4: Commit**

```bash
git add scripts/check-all.ps1 README.md docs/screenshots
git commit -m "Run demo 3 in check-all and document release 3"
```

The controller pushes the branch, checks CI (both jobs at 66/66), captures the web screenshot, and opens the PR. No merge without Dmitry's say-so.
