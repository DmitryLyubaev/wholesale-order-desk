# Release 4: Stock Allocation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Allocate every line of a lines order from its product's available quantity in Delphi, C# and Rust, and hold the order with `INSUFFICIENT_STOCK` when any line is short. The shared cases grow to 76, and a fourth failure demo (C#) is added, so all three apps still give identical answers.

**Architecture:**
- **Shared files first.** The catalogue gains `availableQuantity` and P006. The cases file is amended and extended to 76 cases, demo 4 gets its expectation file, and the checker's self-test moves to the new shape. The checker itself needs no new logic.
- **Each language, in turn,** gains the stock field in its product loader and a separate allocation unit. The unit walks the lines in order, takes the smaller of the line's quantity and what is left, and lists the short products. The priced check calls it and adds the stock reason and sentence.
- **Each shell then shows the new fields:** the CLI and both APIs carry them in `lines`, `GET /api/products` returns `availableQuantity`, and both screens show stock in the picker and two new columns.

**Tech Stack:** unchanged.
- Delphi: 10.2 `dcc32`, via `scripts/build-delphi.ps1`.
- C#: .NET 10.
- Rust: stable, GNU host, always `--locked`, **no new crates**, `Cargo.lock` unchanged.
- Browser page: plain HTML/JS.
- Scripts: PowerShell 7.

**Spec:** `docs/superpowers/specs/2026-11-30-stock-allocation-design.md` (commit `2d9de6c`, plus a one-line wording fix committed with this plan). It builds on the release 1–3 designs in the same folder. Its catalogue table, case tables, texts and demo 4 table are authoritative: copy their values exactly and do not recompute them.

## Global Constraints

- **Everything from releases 1–3 still holds:**
  - Integer cents in 64-bit integers.
  - ASCII-only grammars and locale-free money text.
  - Exact, case-sensitive checker comparison and explicit `null`s.
  - The UTC default date and the validation order.
  - The 16-field success body.
- **Catalogue:**
  - Every product has a required `availableQuantity`, an integer from 0 to 9999. It sits after `name` and before `breaks` in the file, in `GET /api/products` and in each language's product type.
  - Missing, a string (`"4"`), a fraction (`1.5`), negative, or above 9999 is a load error naming the product id.
- **Allocation (lines orders only, after pricing succeeds):**
  - **left[product]** starts at `availableQuantity`.
  - Walk the lines in request order. For each line: `allocated = min(line quantity, left[product])`, `short = line quantity − allocated`, then `left[product] -= allocated`.
  - Prices are unchanged by stock.
- **Reasons:** `holdReasons` order is `OVERDUE_INVOICE`, `EXCEEDS_AVAILABLE_CREDIT`, `INSUFFICIENT_STOCK`.
  - `INSUFFICIENT_STOCK` applies when **any line's `shortQuantity` > 0**. It is decided from the allocated lines, never by a separate comparison of combined quantity against available.
  - Typed totals never get it.
  - `decision`, `reasonCode` and `shortfallCents` follow the release 2 rules unchanged. `shortfallCents` is about credit only.
- **Clerk text:**
  - **Sentence order:** overdue, then credit, then stock, then pending.
  - **Stock sentence:** `Held: not enough stock of {items}.` when it is the first sentence. `There is also not enough stock of {items}.` after an overdue or credit sentence.
  - **`{items}`:** the products that have at least one line with `shortQuantity` > 0, in the order of each product's first line, joined with `, `. Each item is `{productId} ({ordered} ordered, {available} available)`, where ordered is the combined quantity and available is `availableQuantity`.
  - **Pending sentence:** `{pending} in pending payments not yet counted.` still closes every hold with pending > 0, a stock-only hold included.
- **Line object (9 fields, in this order):** `productId`, `productName`, `quantity`, `pricedQuantity`, `unitPriceCents`, `breakMinQuantity`, `lineTotalCents`, `allocatedQuantity`, `shortQuantity`. `lines` stays `null` for a typed total.
- **Demo hook lines,** each occurring exactly once:
  - C# demo 1 (unchanged): `p.Status == PaymentStatus.Cleared`.
  - Rust demo 2 (unchanged): the `open.sort_by(...)` line in `rust/src/overdue.rs`.
  - Delphi demo 3 (unchanged): `if Quantity >= Breaks[I].MinQuantity then`.
  - C# demo 4 (new): `var allocated = Math.Min(line.Quantity, left[line.ProductId]);` in `csharp/src/WholesaleOrderDesk.Core/StockRules.cs`. In the same method, `available` is a `Dictionary<string, int>` of each product's `AvailableQuantity`, and `left` starts as a copy of it. The demo replaces `left[line.ProductId]` on that line with `available[line.ProductId]`.
- **Ports:** C# 5101, Rust 5102, demo 1 5199, demo 2 5198, demo 4 5197. Demo 3 uses no port.
- **Git:**
  - Identity `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>`, already set. Branch `release-4-stock-allocation`, already created.
  - Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
  - Nothing is pushed until the final task.
  - Between Task 1 and Tasks 2, 5 and 8, the shared cases fail against the language not yet updated. That is expected and is not a gate. Unit tests and the self-test must pass at every commit.

### Shared catalogue (unit tests build it in code)

| Id | Name | Breaks (minQuantity: cents) | availableQuantity |
|---|---|---|---|
| P001 | Crushed tomatoes, carton of 12 | 1: 1200 · 10: 1050 · 50: 900 | 60 |
| P002 | Basmati rice, 10 kg sack | 1: 2850 · 5: 2700 · 25: 2000 | 30 |
| P003 | Paper napkins, case of 2000 | 1: 1999 | 9999 |
| P004 | Cool-room shelving unit | 1: 250000 · 5: 230000 | 4 |
| P005 | Walk-in cool room, prefabricated | 1: 500000 | 9999 |
| P006 | Commercial ice machine | 1: 180000 | 0 |

### Shared allocation table (every language's unit tests)

Each row lists allocated/short per line, then the short items as (id, ordered, available).

| Lines | Allocated/short | Short items |
|---|---|---|
| P001:"60" | 60/0 | none |
| P001:"61" | 60/1 | (P001, 61, 60) |
| P001:"40", P001:"21" | 40/0, 20/1 | (P001, 61, 60) |
| P001:"30", P001:"30" | 30/0, 30/0 | none |
| P001:"60", P001:"5" | 60/0, 0/5 | (P001, 65, 60) |
| P001:"31", P006:"1", P001:"30" | 31/0, 0/1, 29/1 | (P001, 61, 60), (P006, 1, 0) |
| P006:"2", P001:"1", P006:"3" | 0/2, 1/0, 0/3 | (P006, 5, 0) |
| P003:"9999" | 9999/0 | none |

### Shared text table (every language's unit tests, through the priced check)

| Customer, as of | Lines | holdReasons | reasonText |
|---|---|---|---|
| C002, 2026-12-01 | P001:"61" | `[INSUFFICIENT_STOCK]` | `Held: not enough stock of P001 (61 ordered, 60 available).` |
| C002, 2026-12-01 | P004:"6" | `[EXCEEDS_AVAILABLE_CREDIT, INSUFFICIENT_STOCK]` | `Held: order exceeds available credit of $3,000.00 by $10,800.00. There is also not enough stock of P004 (6 ordered, 4 available).` |
| C006, 2027-01-15 | P006:"1" | all three | `Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $2,000.00. There is also not enough stock of P006 (1 ordered, 0 available).` |
| C001, 2026-12-01 | P006:"1" | `[INSUFFICIENT_STOCK]` | `Held: not enough stock of P006 (1 ordered, 0 available). $700.00 in pending payments not yet counted.` |

On the C001 row, `shortfallCents` is 0 and `reasonCode` is `INSUFFICIENT_STOCK`. C001 as of 2026-12-01 has available credit 250000 and nothing overdue, because INV-1001 is only 11 days past due.

### Shared loader table (every language's unit tests)

Each of these is a load error naming the product id:
- `availableQuantity` missing;
- `-1`;
- `10000`;
- `"4"` (a string);
- `1.5`.

`0` and `9999` load. The real `data/products.json` loads as 6 products, with P004 at 4 and P006 at 0.

## Review Focus

1. **One product split across non-adjacent lines** must share one stock figure, so splitting cannot get round the hold. This is pinned by CC-69, CC-74 and CC-75 and the allocation table, in Tasks 2, 4 and 7.
2. **A later line that gets nothing** (0 allocated, everything short) must still be reported as a line with `allocatedQuantity: 0`, and a product with 0 available must still be orderable. This is pinned by CC-71, CC-75 and the `P006:"2", P001:"1", P006:"3"` row.
3. **A bad stock figure in the data file** (a string, a fraction, a negative, above 9999) must stop start-up, not load as 0. This is pinned by the loader table.
4. **A stock-only hold for a customer with pending payments** must still end with the pending sentence. No shared case reaches it, so it is pinned by the C001 text row in every language.
5. **The screens before and after Check:** the new columns must be blank before Check, and must show `0` (not blank) for a line with nothing short after it. Any change to the lines, customer or date must clear them. This is pinned in Tasks 3 and 9.

---

### Task 1: Catalogue stock, 76 cases, demo 4 expectations, self-test

**Files:**
- Modify:
  - `data/products.json`, `spec/credit-check-cases.json`, `scripts/tests/test-check.ps1`;
  - `docs/superpowers/specs/2026-11-30-quantity-pricing-design.md` (append an "Amendments" section only);
  - the three five-product loader tests: `delphi/tests/CreditRulesTestCases.pas` (`LoadsFiveProductsFromSharedFile`), `csharp/tests/WholesaleOrderDesk.Tests/ProductStoreTests.cs` and the `products.len() == 5` test in `rust/src/data.rs`.
- Create: `spec/demo-full-stock-per-line-expected.json`.

**Interfaces:**
- Produces: the data and cases that every later task is checked against. The case shape is unchanged.

- [ ] **Step 1: Update `data/products.json`.** Add `availableQuantity` to P001–P005, between `name` and `breaks`, with the values from the shared catalogue table. Append P006 with the name, single break and stock from the same table. Save as UTF-8 without a BOM.
- [ ] **Step 2: Amend and extend `spec/credit-check-cases.json`.**
  - Append the spec's third `amendments` entry, verbatim.
  - In CC-39..CC-51, add `"allocatedQuantity"` (equal to `quantity`) and then `"shortQuantity": 0` after `lineTotalCents` in every line. Change nothing else.
  - Append CC-67..CC-76 from the spec's tables:
    - every 200 body has all 16 fields, and every line has all 9;
    - the C002 and C006 base values come from the spec;
    - `pricedQuantity`, `unitPriceCents` and `breakMinQuantity` follow the spec's "Priced quantities" note;
    - CC-76 uses the existing error shape.
- [ ] **Step 3: Write `spec/demo-full-stock-per-line-expected.json`.** Use the same `{"failures":[{"target","case","field"}]}` shape as the other three files, with target `csharp`. It holds 15 entries:
  - **CC-69** (6): `decision`, `reasonCode`, `reasonText`, `holdReasons`, `lines[1].allocatedQuantity`, `lines[1].shortQuantity`.
  - **CC-74** (3): `reasonText`, `lines[2].allocatedQuantity`, `lines[2].shortQuantity`.
  - **CC-75** (6): the same six fields as CC-69.
- [ ] **Step 4: Append the dated Amendments section to the release 3 design.** Two or three lines: 30 November 2026, CC-39..CC-51 lines gained `allocatedQuantity` and `shortQuantity`, plus a pointer to the release 4 design.
- [ ] **Step 5: Update the self-test** (`scripts/tests/test-check.ps1`).
  - The clean full run expects `delphi: 76/76 passed`.
  - The type guard covers 45 success bodies.
  - Every priced line holds 9 fields.
  - The integer-type check covers `allocatedQuantity` and `shortQuantity`.
  - Keep the existing mutations. Each fake-CLI mutation still targets the case it names.
- [ ] **Step 6: Move the three loader tests from 5 products to 6.**
- [ ] **Step 7: Run the self-test and all three unit suites.**
  - `pwsh scripts/tests/test-check.ps1`
  - `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe`
  - `dotnet test csharp`
  - `cargo test --manifest-path rust/Cargo.toml --locked`

  Expected: all pass. The loaders ignore the new field until their own tasks.
- [ ] **Step 8: Validate the cases file's arithmetic against the spec tables** with a throwaway script in the scratchpad (not committed). For every new case, check:
  - line totals = quantity × the reached price;
  - the order total is the sum of the line totals;
  - the allocation follows the walk;
  - `shortfallCents` is right.

  Expected: no differences.
- [ ] **Step 9: Commit.** Run `git add data spec scripts delphi/tests csharp/tests rust/src/data.rs docs/superpowers/specs/2026-11-30-quantity-pricing-design.md`, then commit with the message "Add stock to the catalogue and the release 4 cases".

---

### Task 2: Delphi stock unit, loader field, priced check and CLI (CLI passes 76/76)

**Files:**
- Create: `delphi/src/StockRules.pas`.
- Modify:
  - `delphi/src/PricingRules.pas`: `TProduct` gains `AvailableQuantity: Integer` after `Name`; `TPricedLine` gains `AllocatedQuantity, ShortQuantity: Integer`, which `PriceOrder` sets to 0.
  - `delphi/src/ProductData.pas`: read and validate the field.
  - `delphi/src/CreditRules.pas`.
  - `delphi/src/CreditCheckJson.pas`: two line fields after `lineTotalCents`.
  - `delphi/CreditCheckCli.dpr`, `delphi/src/MainForm.pas` (the call site only), `delphi/WholesaleOrderDesk.dpr` and `delphi/tests/CreditRulesTests.dpr` (uses clauses).
  - `delphi/tests/CreditRulesTestCases.pas`.

**Interfaces:**
- Produces:
  - `TStockShortage = record ProductId: string; OrderedQuantity, AvailableQuantity: Integer; end;`
  - `procedure AllocateStock(const Products: TArray<TProduct>; var Lines: TArray<TPricedLine>);` fills the two fields by the walk.
  - `function StockShortages(const Products: TArray<TProduct>; const Lines: TArray<TPricedLine>): TArray<TStockShortage>;` lists the products with a short line, in first-line order.
  - `function CheckPricedOrder(const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult; const AsOf: TIsoDate): TCreditCheckResult;` replaces the three-argument version. It allocates, then decides.

- [ ] **Step 1: Write the failing tests:**
  - every allocation table row, through `AllocateStock` and `StockShortages`;
  - every loader table row;
  - every text table row, through `CheckPricedOrder` (holdReasons, reasonCode, reasonText, shortfall);
  - a JSON test asserting the 9 line fields in order.

  Update the existing `MakeCatalogue` to the six-product shared catalogue.
- [ ] **Step 2: Build the tests and see them fail.** Run `pwsh scripts/build-delphi.ps1 -Project tests`. Expected: compile errors (no `StockRules`, wrong `CheckPricedOrder` arity).
- [ ] **Step 3: Implement.** Refactor `CheckCredit`'s body into a private routine that also takes the shortages:
  - `CheckCredit` passes none.
  - `CheckPricedOrder` copies `Priced.Lines`, calls `AllocateStock`, then calls the routine with `StockShortages` and attaches the lines.
  - The stock reason and sentence follow the Global Constraints. The pending sentence logic is unchanged.
- [ ] **Step 4: Run the unit tests.** Run `pwsh scripts/build-delphi.ps1 -Project tests; delphi/bin/CreditRulesTests.exe`. Expected: all pass (123 existing plus the new ones).
- [ ] **Step 5: Build the CLI and form, then run the shared cases against Delphi.** Run `pwsh scripts/build-delphi.ps1; pwsh scripts/check.ps1 -Target delphi`. Expected: `delphi: 76/76 passed`.
- [ ] **Step 6: Commit.** Use the message "Allocate stock in Delphi and hold short orders".

---

### Task 3: Delphi form stock display

**Files:**
- Modify: `delphi/src/MainForm.pas`, `delphi/src/MainForm.dfm`.

**Interfaces:**
- Consumes: `TProduct.AvailableQuantity`, `TPricedLine.AllocatedQuantity` and `TPricedLine.ShortQuantity` from Task 2.

- [ ] **Step 1: Update the breaks label.** `ShowBreaks` appends `' · ' + IntToStr(P.AvailableQuantity) + ' available'`, giving for example `$12.00 · 10+ $10.50 · 50+ $9.00 · 60 available`.
- [ ] **Step 2: Add the two columns.** `lvLines` gains **Alloc** and **Short** columns after **Line**.
  - They are blank before Check and filled from the result after it, `0` included.
  - The existing clearing on any change to lines, customer or date also blanks them.
  - Tab order and the release 3 layout are otherwise unchanged.
- [ ] **Step 3: Build and drive the form.** Run `pwsh scripts/build-delphi.ps1`, then drive it with the release 3 approach. The approach is the WM_COMMAND smoke driver; mask control IDs to 16 bits.
  - Enter C002 with P001 × 40 and P001 × 21, then Check.
  - **Expected:** HOLD, the CC-69 text, and Alloc/Short reading 40/0 and 20/1.
  - Save the screenshot as `docs/screenshots/delphi-stock.png`.
- [ ] **Step 4: Commit.** Use the message "Show stock on the Delphi form".

---

### Task 4: C# core: stock field, allocation, priced check

**Files:**
- Create:
  - `csharp/src/WholesaleOrderDesk.Core/StockRules.cs`;
  - `csharp/tests/WholesaleOrderDesk.Tests/StockRulesTests.cs`.
- Modify:
  - `Models.cs`: `Product(string Id, string Name, int AvailableQuantity, IReadOnlyList<PriceBreak> Breaks)`; `PricedLine` gains `int AllocatedQuantity, int ShortQuantity` as its last two positional parameters; new `StockShortage(string ProductId, int OrderedQuantity, int AvailableQuantity)`.
  - `ProductStore.cs`: read and validate the field.
  - `PricingRules.cs`: new lines start 0/0.
  - `CreditRules.cs`.
  - `ProductStoreTests.cs`, `PricingRulesTests.cs` and `CreditRulesTests.cs` (constructor updates and new rows).

**Interfaces:**
- Produces:
  - `StockRules.Allocate(IReadOnlyList<Product> catalogue, IReadOnlyList<PricedLine> lines) -> IReadOnlyList<PricedLine>`, with the demo 4 hook line exactly as in Global Constraints.
  - `StockRules.Shortages(IReadOnlyList<Product> catalogue, IReadOnlyList<PricedLine> allocated) -> IReadOnlyList<StockShortage>`.
  - `CreditRules.CheckPricedOrder(Customer c, IReadOnlyList<Product> catalogue, PricingResult priced, DateOnly asOf)` replaces the three-argument version.
  - `Evaluate` gains a shortages parameter; `Check` passes an empty list.

- [ ] **Step 1: Write the failing tests.** Cover the allocation table, the loader table and the text table. Demo 4's script enforces the hook line's single occurrence, so no unit test does.
- [ ] **Step 2: Run the tests and see them fail.** Run `dotnet test csharp`. Expected: build errors.
- [ ] **Step 3: Implement.** Follow the Interfaces block and the Global Constraints.
  - `CreditCheckEndpoints.cs` passes the catalogue it already holds to the new `CheckPricedOrder`; that is its only change in this task.
  - The `ApiTests.cs` assertions that each line has 7 fields become 9.
  - Write `Allocate` in this exact shape, because demo 4 edits it:

```csharp
var available = catalogue.ToDictionary(p => p.Id, p => p.AvailableQuantity);
var left = new Dictionary<string, int>(available);
var result = new List<PricedLine>(lines.Count);
foreach (var line in lines)
{
    var allocated = Math.Min(line.Quantity, left[line.ProductId]);
    left[line.ProductId] -= allocated;
    result.Add(line with { AllocatedQuantity = allocated, ShortQuantity = line.Quantity - allocated });
}
return result;
```

- [ ] **Step 4: Run the tests.** Run `dotnet test csharp`. Expected: all pass.
- [ ] **Step 5: Commit.** Use the message "Allocate stock in the C# core".

---

### Task 5: C# API carries stock; parity 76/76; demo 1 unchanged

**Files:**
- Modify: `csharp/tests/WholesaleOrderDesk.Tests/ApiTests.cs`, and `csharp/src/WholesaleOrderDesk.Api/CreditCheckEndpoints.cs` only if a new test shows a gap.

**Interfaces:**
- Consumes: Task 4's `CheckPricedOrder`, already wired into the endpoint.

- [ ] **Step 1: Add the API tests.**
  - Line keys come in the Global Constraints order.
  - `GET /api/products` returns 6 items, with keys in the order `id`, `name`, `availableQuantity`, `breaks`, and P006 `availableQuantity` 0.
  - A raw-JSON CC-69 request returns `lines[1]` with `"allocatedQuantity":20,"shortQuantity":1`.
- [ ] **Step 2: Run the tests.** Run `dotnet test csharp`. Expected: all pass. A failure here is a real gap: fix it in the endpoint.
- [ ] **Step 3: Run the parity check.** Start the API on 5101 (as `check-all.ps1` does), then run `pwsh scripts/check.ps1 -Target csharp -CSharpUrl http://localhost:5101`. Expected: `csharp: 76/76 passed`. Stop only the API process you started; never kill other dotnet processes.
- [ ] **Step 4: Run demo 1.** Run `pwsh scripts/demo-pending-bug.ps1`. Expected: it passes with its unchanged expected set.
- [ ] **Step 5: Commit.** Use the message "Return stock allocation from the C# API".

---

### Task 6: Demo 4, each line allocated from the full stock (C#)

**Files:**
- Create: `scripts/demo-full-stock-per-line-bug.ps1`.

**Interfaces:**
- Consumes: the hook line from Task 4 and `spec/demo-full-stock-per-line-expected.json` from Task 1.

- [ ] **Step 1: Write the script by copying the shape of `scripts/demo-pending-bug.ps1`.**
  - Default port 5197.
  - In the copy's `StockRules.cs`, replace `Math.Min(line.Quantity, left[line.ProductId])` with `Math.Min(line.Quantity, available[line.ProductId])`.
  - Stop unless the original occurs exactly once.
  - Headline case: CC-69.
  - Compare against the new expectation file. The `finally` block deletes the copy and stops only the API it started.
- [ ] **Step 2: Run it.** Run `pwsh scripts/demo-full-stock-per-line-bug.ps1`. Expected: `Demo passed: exactly the expected 3 cases failed`. Confirm that `git status` shows no change under `csharp/`.
- [ ] **Step 3: Commit.** Use the message "Add demo 4: each line allocated from the full stock".

---

### Task 7: Rust library: stock field, allocation, priced check

**Files:**
- Create: `rust/src/stock.rs`.
- Modify:
  - `rust/src/lib.rs`;
  - `rust/src/pricing.rs`: `Product` gains `available_quantity: u32` between `name` and `breaks`; `PricedLine` gains `allocated_quantity: u32, short_quantity: u32` after `line_total_cents`; pricing sets both to 0;
  - `rust/src/data.rs`: load and validate the field, with the loader table tests;
  - `rust/src/rules.rs`.

**Interfaces:**
- Produces:
  - `pub struct StockShortage { pub product_id: String, pub ordered_quantity: u32, pub available_quantity: u32 }`;
  - `pub fn allocate(products: &[Product], lines: &mut [PricedLine])`;
  - `pub fn shortages(products: &[Product], lines: &[PricedLine]) -> Vec<StockShortage>`;
  - `pub fn check_priced_order(c: &Customer, products: &[Product], order: PricedOrder, as_of: &IsoDate) -> CreditCheckResult`, which replaces the three-argument version.
  - `check_credit` keeps its signature and shares an internal routine that takes the shortages.

- [ ] **Step 1: Write the failing tests** (allocation table, loader table and text table) as `#[cfg(test)]` modules in `stock.rs`, `data.rs` and `rules.rs`.
- [ ] **Step 2: Run the tests and see them fail.** Run `cargo test --manifest-path rust/Cargo.toml --locked`.
- [ ] **Step 3: Implement.** Follow the Interfaces block and the Global Constraints.
  - Use `min` on the remaining amount kept in a `HashMap<&str, u32>`. Use no new crates.
  - `rust/src/api.rs` passes the products it already holds to the new `check_priced_order`; that is its only change in this task.
  - The `rust/tests/api.rs` assertions that each line has 7 fields become 9.
- [ ] **Step 4: Run the tests.** Run `cargo test --manifest-path rust/Cargo.toml --locked`. Expected: all pass.
- [ ] **Step 5: Commit.** Use the message "Allocate stock in the Rust library".

---

### Task 8: Rust API carries stock; parity 76/76; demo 2 unchanged

**Files:**
- Modify: `rust/tests/api.rs`, and `rust/src/api.rs` only if a new test shows a gap.

- [ ] **Step 1: Add the API tests.** Make the same three assertions as Task 5 Step 1.
- [ ] **Step 2: Run the tests.** Expected: all pass. A failure here is a real gap: fix it in `api.rs`.
- [ ] **Step 3: Run the parity check.** Run `cargo test --manifest-path rust/Cargo.toml --locked`, then start the API on 5102 and run `pwsh scripts/check.ps1 -Target rust -RustUrl http://localhost:5102`. Expected: all tests pass and `rust: 76/76 passed`.
- [ ] **Step 4: Run demo 2.** Run `pwsh scripts/demo-newest-first-bug.ps1`. Expected: it passes with its unchanged set. Confirm `git diff --stat rust/Cargo.lock` is empty.
- [ ] **Step 5: Commit.** Use the message "Return stock allocation from the Rust API".

---

### Task 9: Browser page stock display

**Files:**
- Modify: `web/app.js`, `web/index.html` (only if the table header lives there) and `web/styles.css`.

- [ ] **Step 1: Update the picker text.** `formatBreaks` becomes `formatProduct(product)`, returning the breaks text plus `' · ' + availableQuantity + ' available'`. Keep it exported for the Node check. Confirm with `node -e "const a=require('./web/app.js'); console.log(a.formatProduct({availableQuantity:60,breaks:[{minQuantity:1,unitPriceCents:1200},{minQuantity:10,unitPriceCents:1050},{minQuantity:50,unitPriceCents:900}]}))"`. Expected: `$12.00 · 10+ $10.50 · 50+ $9.00 · 60 available`.
- [ ] **Step 2: Add the two columns.** The lines table gains **Alloc** and **Short** after **Line**. Their behaviour before and after Check, and on clearing, is the same as Task 3. The page never allocates.
- [ ] **Step 3: Check the layout.**
  - **Desktop width:** the nine-column table fits inside the card. Widen the card's `max-width` if needed.
  - **At 375px:** the page has no horizontal scroll; the table scrolls inside `.lines-wrap`.
- [ ] **Step 4: Check in the browser against both backends.**
  - Enter CC-69 (C002, P001 × 40 and × 21). Expected: HOLD, the CC-69 text, and 40/0, 20/1.
  - Enter CC-67. Expected: APPROVE with 60/0.
  - Save the screenshot of CC-69 on C# as `docs/screenshots/web-stock.jpg`.
- [ ] **Step 5: Commit.** Use the message "Show stock on the browser page".

---

### Task 10: check-all runs demo 4; README release 4

**Files:**
- Modify: `scripts/check-all.ps1`, `README.md`.

- [ ] **Step 1: Update `check-all.ps1`.**
  - Add `[int]$Demo4Port = 5197` and `Assert-PortFree $Demo4Port`.
  - Run demo 4 after demo 3.
  - The header comment lists all four demos.
- [ ] **Step 2: Run everything.** Run `pwsh scripts/check-all.ps1`. Expected:
  - exit 0;
  - 76/76 for each of Delphi, C# and Rust;
  - all four demos pass;
  - the self-test passes;
  - all three unit suites pass.

  Record the exact counts it prints.
- [ ] **Step 3: Update the README.** Add a release 4 section:
  - **Scope:** one available figure per product; lines filled in entry order; the hold reason and its text; typed totals untouched; nothing reserved.
  - **Changes:** the dated amendment, the 76-case count, and the new P006 product.
  - **Demos:** demo 4 described next to demos 1–3.
  - **Screenshots:** both stock screenshots.
  - **Measured results:** dated 30 November 2026, from Step 2.
  - **History:** label any release 3 "current" figures as history.
  - **Proof:** a "Not proven for release 4" line in the style of release 3's.
  - **Later releases:** remove stock allocation from the list.
- [ ] **Step 4: Commit.** Use the message "Run demo 4 in check-all and document release 4".
