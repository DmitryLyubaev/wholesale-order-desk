# Release 4: stock allocation (design)

Date: 30 November 2026. Status: written for Dmitry's review.
Builds on: `docs/superpowers/specs/2026-11-29-credit-check-design.md` (release 1),
`docs/superpowers/specs/2026-11-29-overdue-hold-design.md` (release 2) and
`docs/superpowers/specs/2026-11-30-quantity-pricing-design.md` (release 3). Everything they
specify still holds unless this document amends it.

## Intent

Release 4 is the fourth feature in the same three growing applications (Delphi, C#, Rust).
Until now an order built from lines was priced and credit-checked, but nobody asked whether
the goods were there. Now each product has a quantity available, every line is allocated
from it, and an order that asks for more than is available is held, with the shortfall
listed beside any credit and overdue reasons.

It shows the "add one feature, port it twice, prove parity" pattern a fourth time, and adds a
fourth failure demonstration, this time against C#. It also prepares the next release
(partial fulfilment): every line now says how much of it can be supplied and how much is
short.

## Goals

- An available quantity for each catalogue product (synthetic data).
- Every line of a lines order allocated from its product's available quantity, by the rules
  below, with expected results written down before code and implemented independently in
  Delphi, C# and Rust.
- A new hold reason, `INSUFFICIENT_STOCK`, combined with the release 2 reasons, so one check
  reports every reason that applies.
- The 66 existing cases kept and amended (dated), plus new stock cases.
- A fourth failure demonstration ("each line allocated from the full stock"), against C#.

## Non-goals

- Shipping part of an order, back orders, or splitting an order (partial fulfilment, the next
  release).
- Saving orders or reserving stock. Nothing is stored; the available quantity is fixed
  synthetic data and is never reduced by a check. The check is still a question, not a
  transaction.
- Several warehouses, stock batches, expiry dates, stock on order, units of measure.
- Editing stock from the screens.
- Any stock check for a typed order total. A typed total has no products, so it is never
  held for stock.
- Allocation anywhere other than the three rules implementations. The browser page never
  allocates.

## Anti-goals

- Any change to the decision, amounts, `holdReasons` or `reasonText` of the 66 existing
  cases.
- A result that depends on how the clerk split one product across lines. Splitting must
  never get round a stock hold.
- Any change to price because of stock. Lines are priced on the quantity ordered, as in
  release 3, whether or not they are short.
- Any change to the three existing demonstrations' expected failure sets.
- The same anti-goals as before: no drifting ports, no workplace material, Gmail identity
  only, repository private until Dmitry approves publication.

## Approaches considered

**What a stock shortfall does** (Dmitry chose):

1. **Hold the order (chosen).** A shortfall is a hold reason, listed with the credit and
   overdue reasons. The price stays on the quantity ordered. Partial fulfilment can later
   turn this hold into "ship what is there".
2. Approve, but flag the shortfall. Rejected: the decision would stay about credit only, and
   an "approved" order that cannot be filled would have to be reinterpreted by the next
   release.

**How stock is recorded** (Dmitry chose):

1. **One available figure per product (chosen).** Each product has `availableQuantity`: what
   is on hand and not promised elsewhere. Small rules and sharp boundary cases.
2. Dated batches, earliest expiry first, expired batches not counted. Rejected: it roughly
   doubles the rules, cases and screen changes, and shelving and cool rooms do not expire.

**Builder's calls, recorded here:**

- Allocation lives in its own rules unit or module in each language, composed by the
  existing credit check, as pricing was in release 3.
- Stock is a field of each product in `data/products.json`, not a separate file, so a product
  can never exist without a stock figure.
- `INSUFFICIENT_STOCK` comes last in `holdReasons`, after the release 2 reasons, so no existing
  reason changes position and money problems lead the clerk text.
- The decision comes from the per-line allocation (any line short), not from a separate
  per-product comparison. Under correct allocation the two agree; pinning one source of truth
  is what lets demo 4 show a wrong allocation changing the decision.
- The fourth demonstration runs against C#, continuing the rotation (C#, Rust, Delphi, C#).
- The new cases avoid customers with payments and quantities exactly at a price break, so the
  three existing demonstrations' expected failure sets stay exactly as they are.

## Rules

### Catalogue (`data/products.json`)

Each product gains one required field:

```json
{ "id": "P004", "name": "Cool-room shelving unit", "availableQuantity": 4, "breaks": [ ... ] }
```

`availableQuantity` is an integer from 0 to 9999. Missing, not an integer, negative or above
9999 is a load error (the program refuses to start, as for every other catalogue rule).

### Allocation

Allocation runs only for a lines order, after pricing has succeeded (so only valid lines with
known products and combined quantities of 9999 or less reach it).

1. For each product, **left** starts at its `availableQuantity`.
2. Walk the lines in request order. For each line:
   - `allocatedQuantity` = the smaller of the line's quantity and **left** for its product;
   - `shortQuantity` = the line's quantity minus `allocatedQuantity`;
   - **left** for that product goes down by `allocatedQuantity`.

So earlier lines are filled first, and once a product runs out every later line for it is
wholly short. The total allocated for a product never exceeds its available quantity.

**Pinned for demo 4:** in each implementation, the expression that takes the smaller of the
line's quantity and what is left appears exactly once in the allocation unit. In C# it is one
line of the form `var allocated = Math.Min(quantity, left);` (exact text fixed by the plan),
and the demo changes `left` to the product's full available quantity.

### Decision and reasons (amends release 2)

`holdReasons` is an ordered list:
1. `OVERDUE_INVOICE` if `overdueCents > 0` (unchanged)
2. `EXCEEDS_AVAILABLE_CREDIT` if the order total is greater than available credit (unchanged)
3. `INSUFFICIENT_STOCK` if any line's `shortQuantity` is above 0 (new; never for a typed total)

`decision`, `reasonCode` and `shortfallCents` follow the release 2 rules unchanged: hold when
the list is non-empty, `reasonCode` is its first entry, and `shortfallCents` is about credit
only (0 on a stock-only hold).

### Clerk text (amends release 2)

The stock sentence goes after the overdue and credit sentences and before the pending
sentence:

| Situation | Sentence |
|---|---|
| Stock short, no earlier sentence | `Held: not enough stock of {items}.` |
| Stock short, after an overdue or credit sentence | `There is also not enough stock of {items}.` |

`{items}` lists each product that has at least one short line, in the order of that product's
first line in the request, joined with `, `. Each item is
`{productId} ({ordered} ordered, {available} available)`, where `{ordered}` is the product's
combined quantity and `{available}` its `availableQuantity`, both plain integers.

Example: `Held: not enough stock of P001 (61 ordered, 60 available), P006 (1 ordered, 0 available).`

All other sentences, and the approve text, are unchanged. In particular the release 2 pending
sentence still closes any hold with pending payments above 0, a stock-only hold included
(builder's call, settled during the design review: it keeps the release 2 rule untouched).
No shared case can reach that path without changing demo 1's expected failures, so each
implementation covers it in its own unit tests: a stock-only hold for C001 reads
`Held: not enough stock of … . $700.00 in pending payments not yet counted.`

### Validation order

Unchanged. Stock is never an error: a valid order for more than is available gets a 200 with
a hold. Every 400 and 404 of release 3 still wins over a stock shortfall.

## API contract changes (C# and Rust, identical)

- `GET /api/products`: each item gains `availableQuantity` (after `name`, before `breaks`).
- `POST /api/credit-checks`: the request is unchanged. The success body keeps its 16 fields.
  Each entry of `lines` gains two fields, for 9 in total:

```json
{ "productId": "P001", "productName": "Crushed tomatoes, carton of 12", "quantity": 21,
  "pricedQuantity": 61, "unitPriceCents": 900, "breakMinQuantity": 50, "lineTotalCents": 18900,
  "allocatedQuantity": 20, "shortQuantity": 1 }
```

`lines` stays `null` for a typed total.

### Delphi command line

Unchanged arguments. Its JSON output carries the same two new line fields.

## Screens

- **Product picker, both screens:** shows the available quantity beside the breaks, for
  example `$12.00 · 10+ $10.50 · 50+ $9.00 · 60 available`.
- **Lines list, both screens:** after Check, each line also shows its allocated and short
  quantities, filled from the result. Before Check they are blank, as the priced columns are.
  Neither screen allocates anything itself.
- **Result:** unchanged; the decision and the full `reasonText` already show every reason.

```
│ ┌ Product ─────────────── Qty  Priced as  Unit   Break  Line    Alloc  Short ┐ │
│ │ P001 Crushed tomatoes…   40      61     $9.00   50+  $360.00    40      0  │ │
│ │ P001 Crushed tomatoes…   21      61     $9.00   50+  $189.00    20      1  │ │
│ └──────────────────────────────────────────────────────────────────────────┘ │
│ Available credit $3,000.00   HOLD                                             │
│ Held: not enough stock of P001 (61 ordered, 60 available).                    │
```

## Synthetic catalogue

The five products gain stock, and one product is appended:

| Id | Name | Breaks (minQuantity: price) | availableQuantity |
|---|---|---|---|
| P001 | Crushed tomatoes, carton of 12 | 1: $12.00 · 10: $10.50 · 50: $9.00 | 60 |
| P002 | Basmati rice, 10 kg sack | 1: $28.50 · 5: $27.00 · 25: $20.00 | 30 |
| P003 | Paper napkins, case of 2000 | 1: $19.99 | 9999 |
| P004 | Cool-room shelving unit | 1: $2,500.00 · 5: $2,300.00 | 4 |
| P005 | Walk-in cool room, prefabricated | 1: $5,000.00 | 9999 |
| P006 | Commercial ice machine | 1: $1,800.00 | 0 |

P003 and P005 are at 9999 so that CC-44 and CC-45 (9999 units each) stay fully allocated and
unchanged. Every other existing lines case also stays within stock: P001 at most 50, P002 at
most 25, P004 at most 1. P006 is the product with nothing available.

## Shared cases (`spec/credit-check-cases.json`)

### Dated amendment to the existing cases (30 November 2026, release 4)

- `amendments` gains a third entry:
  `{"date": "2026-11-30", "release": 4, "summary": "Every line in CC-39..CC-51 gains allocatedQuantity (equal to quantity) and shortQuantity 0; decisions, amounts, holdReasons and reasonText unchanged. CC-67..CC-76 added."}`
- In CC-39 to CC-51, every entry of `lines` gains `"allocatedQuantity"` equal to its
  `quantity` and `"shortQuantity": 0`. Nothing else changes. Typed-total cases keep
  `"lines": null`.
- The release 3 design gets a short dated "Amendments" section pointing here. Nothing else in
  it is edited.

### New successful cases

All use customer C002 (limit 300000, owed 0, pending 0, available 300000) and `asOfDate`
2026-12-01, except CC-73. P001 lines here all price at the 50 break ($9.00), because every
P001 combined quantity is 60 or more.

| Case | Lines (product: quantity) | Line totals | orderTotalCents | Allocated / short per line | holdReasons |
|---|---|---|---|---|---|
| CC-67 exactly the stock | P001: "60" | 54000 | 54000 | 60/0 | `[]` |
| CC-68 one over the stock | P001: "61" | 54900 | 54900 | 60/1 | `[INSUFFICIENT_STOCK]` |
| CC-69 split lines over the stock | P001: "40", P001: "21" | 36000, 18900 | 54900 | 40/0, 20/1 | `[INSUFFICIENT_STOCK]` |
| CC-70 split lines exactly at the stock | P001: "30", P001: "30" | 27000, 27000 | 54000 | 30/0, 30/0 | `[]` |
| CC-71 nothing available | P006: "1" | 180000 | 180000 | 0/1 | `[INSUFFICIENT_STOCK]` |
| CC-72 over credit and over stock | P004: "6" | 1380000 | 1380000 | 4/2 | `[EXCEEDS_AVAILABLE_CREDIT, INSUFFICIENT_STOCK]` |
| CC-73 all three reasons | P006: "1" (customer C006, as of 2027-01-15) | 180000 | 180000 | 0/1 | `[OVERDUE_INVOICE, EXCEEDS_AVAILABLE_CREDIT, INSUFFICIENT_STOCK]` |
| CC-74 two short products, interleaved | P001: "31", P006: "1", P001: "30" | 27900, 180000, 27000 | 234900 | 31/0, 0/1, 29/1 | `[INSUFFICIENT_STOCK]` |
| CC-75 an earlier line takes it all | P001: "60", P001: "5" | 54000, 4500 | 58500 | 60/0, 0/5 | `[INSUFFICIENT_STOCK]` |

Priced quantities: P001 61 in CC-68, CC-69 and CC-74; 60 in CC-67 and CC-70; 65 in CC-75.
Everything else prices as its own quantity. CC-72's P004 prices at the 5 break ($2,300.00).

Decision, reason code, shortfall and text:
- CC-67, CC-70: approve, `WITHIN_AVAILABLE_CREDIT`, shortfall 0,
  `Approved: order is within available credit of $3,000.00.`
- CC-68, CC-69: hold, `INSUFFICIENT_STOCK`, shortfall 0,
  `Held: not enough stock of P001 (61 ordered, 60 available).`
- CC-71: hold, `INSUFFICIENT_STOCK`, shortfall 0,
  `Held: not enough stock of P006 (1 ordered, 0 available).`
- CC-72: hold, `EXCEEDS_AVAILABLE_CREDIT`, shortfall 1080000,
  `Held: order exceeds available credit of $3,000.00 by $10,800.00. There is also not enough stock of P004 (6 ordered, 4 available).`
- CC-73: C006 as in CC-50 (limit 100000, owed 120000, available -20000, overdue 120000, oldest
  INV-6001 at 64 days). Hold, `OVERDUE_INVOICE`, shortfall 200000,
  `Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $2,000.00. There is also not enough stock of P006 (1 ordered, 0 available).`
- CC-74: hold, `INSUFFICIENT_STOCK`, shortfall 0,
  `Held: not enough stock of P001 (61 ordered, 60 available), P006 (1 ordered, 0 available).`
- CC-75: hold, `INSUFFICIENT_STOCK`, shortfall 0,
  `Held: not enough stock of P001 (65 ordered, 60 available).`
- All except CC-73: overdue 0, oldest fields null.

### New error case

| Case | Lines | Other | Status | error.code |
|---|---|---|---|---|
| CC-76 unknown customer, short order | P006: "1" | customer C999 | 404 | CUSTOMER_NOT_FOUND |

That makes 76 cases in total: 45 successful and 31 errors.

What the new cases pin:
- CC-67 and CC-68 are the stock boundary on one line.
- CC-69, CC-70 and CC-75 are the boundary across split lines, and the fill order (earlier lines
  first, a later line wholly short).
- CC-71 is a product with nothing available.
- CC-72 and CC-73 combine the stock reason with the release 2 reasons, in order, with the
  "There is also" sentence.
- CC-74 lists two short products in first-line order, with interleaved lines.
- CC-76 shows that a shortfall never beats a validation error.

## Failure demonstrations

### Demos 1, 2 and 3 (existing)

Unchanged, with the same expected failure sets. The new cases use C002 and C006 (no payments,
so demos 1 and 2 cannot touch them) and no combined quantity exactly at a break other than
the first (so demo 3 cannot touch them). The amended lines cases gain the same two fields on
both sides of every comparison.

### Demo 4 (new, C#): each line allocated from the full stock

`scripts/demo-full-stock-per-line-bug.ps1` (port 5197) copies the C# solution to a scratch
folder. In the allocation code it changes the pinned `Math.Min(quantity, left)` line so that
`left` becomes the product's full available quantity, and stops unless that line occurs
exactly once. It builds and starts the API from the copy, runs the checker against it, and
passes only if the failures equal `spec/demo-full-stock-per-line-expected.json` exactly. It
deletes the copy and stops the API in a `finally`.

Under the bug, every line is compared with the whole stock on its own, so splitting a product
across lines gets round the hold. Exactly these 3 cases fail:

| Case | Fields that differ under the bug |
|---|---|
| CC-69 | lines[1].allocatedQuantity (21), lines[1].shortQuantity (0), decision, reasonCode, reasonText, holdReasons |
| CC-75 | lines[1].allocatedQuantity (5), lines[1].shortQuantity (0), decision, reasonCode, reasonText, holdReasons |
| CC-74 | lines[2].allocatedQuantity (30), lines[2].shortQuantity (0), reasonText (only P006 listed) |

CC-70 is unaffected (each line is within stock either way), and single-line cases are
unaffected.

## Checks and scripts

- `check.ps1` needs no new logic: nested comparison already reports `lines[1].shortQuantity`
  style paths.
- Its self-test (`scripts/tests/test-check.ps1`) hard-codes the release 3 shape and must move
  in the same commit as the cases file: the clean run reports 76/76, the type guard covers 45
  success bodies, every line has 9 fields, and the integer check covers the two new fields.
- `check-all.ps1` runs demo 4 after demos 1 to 3, and adds port 5197 to its "port must be
  free" checks.
- CI's workflow file needs no change; it runs the self-test and both APIs against whatever
  the cases file holds.

## Build order and done

1. Data and cases: `availableQuantity` and P006 in `data/products.json`, the amendment to
   CC-39 to CC-51, the 10 new cases, demo 4's expectation file, the release 3 design's
   Amendments note, and the checker's self-test. Adding P006 breaks existing unit tests that
   expect five products (for example `rust/src/data.rs` and the C# product store tests);
   they move to six in the same commit, so every commit keeps the unit tests and the self-test green.
2. Delphi: the allocation unit, the credit check composing it, the products loader's new
   field, the JSON output, the form's picker text and columns, and tests.
3. C#: the same, plus `availableQuantity` in `GET /api/products`, and tests. Demo 4. Demo 1
   must still pass unchanged.
4. Rust: the same. Demo 2 must still pass unchanged.
5. Browser page: picker text and the two columns.
6. README: release 4 scope, dated measured results, all four demos, new screenshots.

Release 4 is done when `check-all.ps1` reports 76 out of 76 for each of Delphi, C# and Rust
on this machine, all four demos pass with exactly their expected failure sets, and CI is
green for C# and Rust on 76 out of 76.

## Left to the builder

- Internal structure within the "separate allocation unit composed by the credit check"
  approach.
- The exact text of the pinned C# allocation line (fixed in the plan, then never changed).
- Column headings, widths and how a short line is highlighted, keeping the sketch's content.
- The wording of load-error messages for a bad `availableQuantity`.

## Amendments

- 3 December 2026 (release 5): every 200 body in the shared cases gained `shipTotalCents` and
  `backOrderTotalCents` (both `null` here) after `lines`; demo 4's expected failure set gained
  CC-84. See `2026-12-03-partial-fulfilment-design.md`.
