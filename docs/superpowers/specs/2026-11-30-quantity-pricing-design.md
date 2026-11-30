# Release 3: quantity pricing (design)

Date: 30 November 2026. Status: written for Dmitry's review.
Builds on: `docs/superpowers/specs/2026-11-29-credit-check-design.md` (release 1) and
`docs/superpowers/specs/2026-11-29-overdue-hold-design.md` (release 2). Everything they
specify still holds unless this document amends it.

## Intent

Release 3 is the third feature in the same three growing applications (Delphi, C#, Rust).
Until now the clerk typed an order total. Now the clerk can build the order from products
and quantities. Each product has quantity price breaks, so the more units on the order, the
lower the unit price. The priced total then goes through the existing credit and overdue
checks unchanged.

It shows the "add one feature, port it twice, prove parity" pattern a third time. It also adds
the first real input structure (a list of lines), and a third failure demonstration, this
time against Delphi.

## Goals

- A product catalogue with quantity price breaks (synthetic data).
- Orders made of lines (product and quantity), priced by the rules below, with expected
  results written down before code and implemented independently in Delphi, C# and Rust.
- The priced total fed into the existing credit check, so every release 1 and 2 rule and hold
  reason applies to a priced order.
- The typed order total kept working in the API and on both screens, so no release 1 or 2 API
  client or case breaks. The command line gains a required `--products` option; its only
  caller is the checker, which is updated in the same release (builder's call, settled during
  the design review).
- The 38 existing cases kept and amended (dated), plus new pricing cases.
- A third failure demonstration ("off by one at a price break"), against the Delphi
  implementation.

## Non-goals

- Stock, allocation of stock, partial fulfilment, order amendments (later releases).
- Saving orders. Nothing is stored; the check is still a question, not a transaction.
- Customer-specific prices, promotions, discounts by value, tax, freight, units of measure.
- Editing the catalogue from the screens.
- Pricing anywhere other than the three rules implementations. The browser page never
  computes a price.

## Anti-goals

- Any change to the decision, amounts or `reasonText` of the 38 existing cases.
- A price that depends on how the clerk split the order into lines.
- Floating-point money or quantities. All money stays whole cents in 64-bit integers.
- The same anti-goals as before: no drifting ports, no workplace material, Gmail identity
  only, repository private until Dmitry approves publication.

## Approaches considered

**How a price break applies** (Dmitry chose):

1. **Whole line at the reached price (chosen).** Every unit gets the price of the highest
   break the quantity reaches. 10 units at the 10+ price can cost less than 9 units. This is
   common in wholesale and gives sharp boundary cases.
2. Each band priced separately (graduated). No cliff, but more arithmetic and less common.

**The same product on two lines** (Dmitry chose):

1. **Combine them (chosen).** Quantities of the same product are added up first. Every line
   for that product gets the unit price the combined quantity reaches. The lines stay as the
   clerk entered them.
2. Price each line on its own. Simpler, but the price depends on how the order was split.
3. Reject a repeated product. Simplest, but it pushes the work onto the clerk.

**Where pricing enters the contract** (Dmitry chose):

1. **The credit check takes order lines (chosen).** The existing request accepts `lines` as
   an alternative to `orderTotal`, and the response carries the priced lines. One request
   gives one answer, and the shared cases test pricing and credit together.
2. A separate quote endpoint, with the screen passing the total on to the credit check.
   Rejected: the shared cases could not test the whole flow, and a clerk could check credit
   against a stale quote.
3. Both. Rejected: two endpoints to build and test three times over.

**Builder's calls, recorded here:**

- Pricing lives in its own rules unit or module in each language, composed by the existing
  credit check, as the overdue rule was in release 2.
- The catalogue is its own file, `data/products.json`, next to `data/customers.json`.
- Quantities arrive as text (`"10"`), the same way the order total does. This lets the
  shared cases send bad quantities (`"1.5"`, `""`, `"-1"`) through all three implementations,
  the command line included.
- The third demonstration runs against Delphi, so each language has one.

## Rules

### Catalogue (`data/products.json`)

```json
{
  "products": [
    {
      "id": "P001",
      "name": "Crushed tomatoes, carton of 12",
      "breaks": [
        { "minQuantity": 1, "unitPriceCents": 1200 },
        { "minQuantity": 10, "unitPriceCents": 1050 },
        { "minQuantity": 50, "unitPriceCents": 900 }
      ]
    }
  ]
}
```

A load error (the program refuses to start, as for a bad customers file) when any of these
fails:
- `id` is a non-empty string, unique in the file. `name` is a non-empty string.
- `breaks` is a non-empty array. The first break has `minQuantity` 1. `minQuantity` values
  are integers that strictly increase, and none is above 9999.
- `unitPriceCents` is an integer from 1 to 99,999,999,999.

Prices are not required to fall as quantity rises. That is a catalogue choice, not a rule
(builder's call).

### Order lines

An order is either a typed total (release 1 grammar, unchanged) or a list of 1 to 100 lines.
Never both, never neither.

Each line has a `productId` and a `quantity`, both text:
- **Product:** must match a catalogue `id` exactly (case-sensitive). Otherwise the error is
  `UNKNOWN_PRODUCT`.
- **Quantity grammar:** exactly `^[0-9]{1,4}$` with ASCII digits only, and a value from 1 to
  9999. Leading zeros are allowed (`"010"` is 10), as they are for the order total. Anything
  else (`"0"`, `"-1"`, `"1.5"`, `""`, `" 5"`, `"10000"`, full-width digits) is
  `INVALID_QUANTITY`.

### Pricing

1. **Combined quantity:** for each product, add up the quantities of every line for that
   product. A combined quantity above 9999 is `INVALID_QUANTITY`.
2. **Reached break:** the break with the largest `minQuantity` that is less than or equal to
   the combined quantity. Because every product has a break at 1, there always is one.
3. **Line total** = the line's own quantity × the reached break's `unitPriceCents`. Every
   line of the same product uses the same reached break.
4. **Order total** = the sum of the line totals. If the sum ever exceeds 99,999,999,999 cents
   (the release 1 maximum, 999,999,999.99), the error is `INVALID_ORDER_TOTAL`. Check after
   each addition so no implementation can overflow. The shared catalogue cannot reach this;
   each implementation covers it in its own unit tests with a test catalogue.

**How the reached break is found** (pinned, because demo 3 edits it): start from the first
break, then walk the remaining breaks in order, and move to a break when the combined
quantity is greater than or equal to its `minQuantity`. In Delphi, that comparison is one
line and occurs exactly once in the pricing unit:
`if Quantity >= Breaks[I].MinQuantity then`.

The order total then goes into the release 2 credit check exactly as a typed total would.
Balance, available credit, overdue, hold reasons, shortfall and clerk text are unchanged.

### Validation order

1. Request shape.
2. Order input. For a typed total, the release 1 grammar. For lines:
   a. walk the lines in request order; for each line, check the quantity grammar, then the
      product;
   b. then the combined quantity per product;
   c. then the order total limit.
3. As-of date.
4. Customer.

So the first bad line wins, and a bad line beats an unknown customer.

## API contract changes (C# and Rust, identical)

### `GET /api/products` (new)

Returns the catalogue in file order:
`[{"id":"P001","name":"Crushed tomatoes, carton of 12","breaks":[{"minQuantity":1,"unitPriceCents":1200}, ...]}, ...]`.

### `POST /api/credit-checks`

A request with lines (CC-46):

```json
{"customerId":"C002","lines":[{"productId":"P001","quantity":"6"},{"productId":"P001","quantity":"6"}],"asOfDate":"2026-12-01"}
```

The response is 400 `INVALID_REQUEST` when:
- both `orderTotal` and `lines` are present, or neither is;
- `lines` is not an array, is empty, or has more than 100 entries;
- a line is not an object, or lacks `productId` or `quantity` as strings. A number such as
  `"quantity": 10` is not a string.

A key that is present with a `null` value counts as present, as `asOfDate` already does in
release 2. So `"lines": null` is not an array, and `"orderTotal": null` alongside `lines` is
both present. Both are `INVALID_REQUEST`.

Each API covers these in its own tests. They are not shared cases.

The success body gains a 16th field, `lines`:
- `null` when the order was a typed total.
- Otherwise, one entry per request line, in request order:

```json
"lines": [
  { "productId": "P001", "productName": "Crushed tomatoes, carton of 12", "quantity": 6,
    "pricedQuantity": 12, "unitPriceCents": 1050, "breakMinQuantity": 10, "lineTotalCents": 6300 },
  { "productId": "P001", "productName": "Crushed tomatoes, carton of 12", "quantity": 6,
    "pricedQuantity": 12, "unitPriceCents": 1050, "breakMinQuantity": 10, "lineTotalCents": 6300 }
]
```

`quantity` is the line's own quantity as an integer (`"010"` becomes 10). `pricedQuantity` is
the product's combined quantity, which is how a screen shows that lines were priced
together. `orderTotalCents` is the computed total.

New error codes, both 400: `INVALID_QUANTITY` and `UNKNOWN_PRODUCT`. The `message` is free
text, is not compared, and names the line number (1-based).

### Delphi command line

```
CreditCheckCli.exe --data <customers.json> --products <products.json> [--as-of <YYYY-MM-DD>] <customerId> <orderTotal>
CreditCheckCli.exe --data <customers.json> --products <products.json> [--as-of <YYYY-MM-DD>] <customerId> --line <productId> <quantity> [--line <productId> <quantity> ...]
```

`--products` is now always required. Each `--line` takes the next two arguments as they are,
so an empty quantity is just an empty argument, and `-1` is a quantity (it fails the grammar),
not an option. `INVALID_QUANTITY` and `UNKNOWN_PRODUCT` exit with code 2.
Mixing a total with lines, a `--line` missing an argument, or more than 100 lines are bad
arguments (exit 1).

## Screens

Both screens keep the typed total. Lines are optional: while the order has at least one
line, the typed total box is read-only and the order is priced from the lines. Removing the
last line makes the box editable again, and empty. Any change to the lines, the customer or
the as-of date clears the previous result.

Before Check, the lines list shows only product and quantity. After Check, it fills in the
priced columns from the result. Neither screen prices anything itself.

```
┌ Credit check ────────────────────────────────────────────────────────┐
│ Customer  [C002 Ridgeway Catering                         v]          │
│ Product   [P001 Crushed tomatoes, carton of 12            v] Qty [ 6 ] [Add] │
│           $12.00 · 10+ $10.50 · 50+ $9.00                              │
│ ┌ Product ──────────────────── Qty  Priced as  Unit    Break  Line ──┐ │
│ │ P001 Crushed tomatoes, c…     6      12      $10.50   10+   $63.00 │ │
│ │ P001 Crushed tomatoes, c…     6      12      $10.50   10+   $63.00 │ │
│ └────────────────────────────────────────────────────────────────────┘ │
│ [Remove line]                                                          │
│ Order total [ 126.00 ]   As of [ 01/12/2026 ]   [Check]               │
│ Available credit $3,000.00   APPROVE                                   │
│ Approved: order is within available credit of $3,000.00.               │
└────────────────────────────────────────────────────────────────────────┘
```

- **Delphi form:** a product picker, a quantity box and an Add button, a lines list, a
  Remove line button. The products load from `products.json` in the same folder as
  `customers.json`. After Check, the read-only total box shows the computed total
  (`126.00`). Tab order runs through the new controls before Order total.
- **Browser page:** the same controls, filled from `GET /api/products`. The quantity is sent
  exactly as typed. A 400 `UNKNOWN_PRODUCT` shows the server's message.
- **Quantity error text, both screens:** `INVALID_QUANTITY` shows
  `Enter a whole quantity from 1 to 9999. Lines for the same product must add up to 9999 or less.`
  One fixed text covers both the single-line and the combined case (CC-57), so neither screen
  depends on the free-text server message (builder's call, settled during the design review).
  The Delphi form shows the same text.
- The picker shows each product's breaks, for example `$12.00 · 10+ $10.50 · 50+ $9.00`.

## Synthetic catalogue

| Id | Name | Breaks (minQuantity: price) |
|---|---|---|
| P001 | Crushed tomatoes, carton of 12 | 1: $12.00 · 10: $10.50 · 50: $9.00 |
| P002 | Basmati rice, 10 kg sack | 1: $28.50 · 5: $27.00 · 25: $20.00 |
| P003 | Paper napkins, case of 2000 | 1: $19.99 (one break only) |
| P004 | Cool-room shelving unit | 1: $2,500.00 · 5: $2,300.00 |
| P005 | Walk-in cool room, prefabricated | 1: $5,000.00 (one break only) |

P003 and P005 have a single break, so no discount ever applies. P005 is priced so that 9999
units go past the unsigned 32-bit range as well as the signed one (4,999,500,000 cents is
above 4,294,967,295).

## Shared cases (`spec/credit-check-cases.json`)

### Dated amendment to the existing cases (30 November 2026)

- `amendments` gains a second entry:
  `{"date": "2026-11-30", "release": 3, "summary": "CC-01..CC-38 gain \"lines\": null; decisions, amounts and reasonText unchanged. CC-39..CC-66 added."}`
- Every 200 body in CC-01 to CC-38 gains `"lines": null`. Nothing else changes.
- The release 2 design gets a short dated "Amendments" section pointing here, as release 1's
  did. Nothing else in it is edited.

### New successful cases

All use `asOfDate` 2026-12-01 except CC-50. Customer C002 (Ridgeway Catering) has limit 300000,
owed 0, pending 0 and available 300000. Its texts are
`Approved: order is within available credit of $3,000.00.` and
`Held: order exceeds available credit of $3,000.00 by {shortfall}.`

| Case | Customer | Lines (product: quantity) | Priced lines (unit, break, line total) | orderTotalCents | Decision | Shortfall |
|---|---|---|---|---|---|---|
| CC-39 one unit | C002 | P001: "1" | 1200, 1, 1200 | 1200 | approve | 0 |
| CC-40 one below a break | C002 | P001: "9" | 1200, 1, 10800 | 10800 | approve | 0 |
| CC-41 at a break | C002 | P001: "10" | 1050, 10, 10500 | 10500 | approve | 0 |
| CC-42 one below top break | C002 | P001: "49" | 1050, 10, 51450 | 51450 | approve | 0 |
| CC-43 at top break | C002 | P001: "50" | 900, 50, 45000 | 45000 | approve | 0 |
| CC-44 single-break product, top quantity | C002 | P003: "9999" | 1999, 1, 19988001 | 19988001 | hold | 19688001 |
| CC-45 past 32-bit | C002 | P005: "9999" | 500000, 1, 4999500000 | 4999500000 | hold | 4999200000 |
| CC-46 two lines combine to a break | C002 | P001: "6", P001: "6" | each 1050, 10, 6300 (priced 12) | 12600 | approve | 0 |
| CC-47 combine across interleaved lines | C002 | P002: "3", P001: "2", P002: "2" | 2700, 5, 8100 (priced 5); 1200, 1, 2400 (priced 2); 2700, 5, 5400 (priced 5) | 15900 | approve | 0 |
| CC-48 lines push over available | C002 | P004: "1", P002: "25", P003: "1" | 250000, 1, 250000; 2000, 25, 50000; 1999, 1, 1999 | 301999 | hold | 1999 |
| CC-49 lines exactly at available | C002 | P004: "1", P002: "25" | 250000, 1, 250000; 2000, 25, 50000 | 300000 | approve | 0 |
| CC-50 lines with both hold reasons | C006 | P003: "1" (as of 2027-01-15) | 1999, 1, 1999 | 1999 | hold | 21999 |
| CC-51 leading zeros | C002 | P001: "010" | 1050, 10, 10500 (quantity 10) | 10500 | approve | 0 |

Unless a priced quantity is shown, `pricedQuantity` equals the line's quantity.
`productName` comes from the catalogue table. CC-40 and CC-41 together show that buying one
more unit costs less.

Hold reasons and texts:
- CC-44, CC-45, CC-48: `holdReasons` `["EXCEEDS_AVAILABLE_CREDIT"]`, overdue 0, oldest null.
  Texts: `Held: order exceeds available credit of $3,000.00 by $196,880.01.`,
  `… by $49,992,000.00.` and `… by $19.99.`
- CC-50: C006 has limit 100000, owed 120000, pending 0, available -20000. As of 2027-01-15,
  as in CC-26: `holdReasons` `["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"]`, overdue
  120000, oldest INV-6001 at 64 days. Text:
  `Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $219.99.`
- All approves: `holdReasons` `[]`, overdue 0, oldest null.

### New error cases

All use `asOfDate` 2026-12-01 unless shown, and customer C002 unless shown.

| Case | Lines (product: quantity) | Other | Status | error.code |
|---|---|---|---|---|
| CC-52 zero | P001: "0" | | 400 | INVALID_QUANTITY |
| CC-53 negative | P001: "-1" | | 400 | INVALID_QUANTITY |
| CC-54 decimal | P001: "1.5" | | 400 | INVALID_QUANTITY |
| CC-55 empty | P001: "" | | 400 | INVALID_QUANTITY |
| CC-56 too large | P001: "10000" | | 400 | INVALID_QUANTITY |
| CC-57 combined too large | P003: "9999", P003: "1" | | 400 | INVALID_QUANTITY |
| CC-58 unknown product | P999: "1" | | 400 | UNKNOWN_PRODUCT |
| CC-59 product id is case-sensitive | p001: "1" | | 400 | UNKNOWN_PRODUCT |
| CC-60 quantity checked before product | P999: "abc" | | 400 | INVALID_QUANTITY |
| CC-61 first bad line wins | P999: "1", P001: "0" | | 400 | UNKNOWN_PRODUCT |
| CC-62 lines checked before date | P001: "0" | asOfDate `2026-02-30` | 400 | INVALID_QUANTITY |
| CC-63 lines checked before customer | P999: "1" | customer C999 | 400 | UNKNOWN_PRODUCT |
| CC-64 unknown customer, good lines | P001: "1" | customer C999 | 404 | CUSTOMER_NOT_FOUND |
| CC-65 leading space | P001: " 5" | | 400 | INVALID_QUANTITY |
| CC-66 full-width digits | P001: "１０" | | 400 | INVALID_QUANTITY |

That makes 66 cases in total: 36 successful and 30 errors.

What the new cases pin:
- CC-39 to CC-43 are the break boundaries, and CC-40/CC-41 the "one more costs less" cliff.
- CC-44 is the top quantity on a product with no discount.
- CC-45 catches 32-bit arithmetic, signed or unsigned.
- CC-46 and CC-47 are combining, including interleaved lines and order preserved.
- CC-48 and CC-49 are the credit boundary reached through lines.
- CC-50 shows a priced order going through both release 2 hold reasons.
- CC-51 and CC-52 to CC-56, CC-65 and CC-66 are the quantity grammar. CC-66 catches a
  "digit" test that accepts Unicode digits.
- CC-57 is the combined limit, checked after the per-line walk.
- CC-58 to CC-64 are product matching and the validation order.

## Failure demonstrations

### Demos 1 and 2 (existing)

Unchanged. The new cases use C002 and C006, which have no payments, so neither bug touches
them. Their expectation files stay as they are; both sides of every amended case carry
`"lines": null`.

### Demo 3 (new, Delphi): off by one at a price break

`scripts/demo-break-off-by-one-bug.ps1` copies `delphi/` to a scratch folder. It changes the
one line `if Quantity >= Breaks[I].MinQuantity then` in the pricing unit to `>`, and stops
unless that line occurs exactly once. It builds the command line program from the copy with
the local 10.2 compiler, runs the checker against it, and passes only if the failures equal
`spec/demo-break-off-by-one-expected.json` exactly. It deletes the copy in a `finally`.

Under the bug, a quantity exactly at a break other than the first gets the previous break's
price. Exactly these 6 cases fail:

| Case | Fields that differ under the bug |
|---|---|
| CC-41, CC-51 | lines[0].unitPriceCents, lines[0].breakMinQuantity, lines[0].lineTotalCents, orderTotalCents (12000) |
| CC-43 | lines[0].unitPriceCents, lines[0].breakMinQuantity, lines[0].lineTotalCents, orderTotalCents (52500) |
| CC-47 | the same three fields on lines[0] and lines[2] (P002 at 2850), orderTotalCents (16650) |
| CC-48 | the same three fields on lines[1] (P002 at 2700), orderTotalCents (319499), shortfallCents (19499), reasonText |
| CC-49 | the same three fields on lines[1], orderTotalCents (317500), decision, reasonCode, reasonText, shortfallCents (17500), holdReasons |

CC-44 and CC-45 are unaffected because P003 and P005 have one break, so the loop never runs.

## Checks and scripts

- `check.ps1` sends `lines` instead of `orderTotal` when the case has lines. For the command
  line, it passes `--products` always and `--line <productId> <quantity>` for each line,
  including empty quantities.
- **Nested comparison:** arrays of objects (only `lines` so far) are compared element by
  element and field by field. A difference is reported as a path such as
  `lines[1].unitPriceCents`. A different number of lines is reported as `lines`. Unexpected
  and missing nested fields fail and are reported by path, as at the top level. Arrays of
  plain values (`holdReasons`) are still compared and reported as a whole.
- The checker's self-test gains mutations for a changed nested field, an extra nested field,
  a missing nested field and a different line count.
- `check-all.ps1` builds and runs demo 3 at the end, after demos 1 and 2.
- CI is unchanged apart from the new case count (66).

## Build order and done

1. Data and cases: `data/products.json`, the amendment to the 38 cases, the 28 new cases,
   demo 3's expectation file, the release 2 design's Amendments note. Update the checker
   (lines, `--products`, `--line`, nested paths) and its self-test.
2. Delphi: a pricing rules unit, the credit check composing it, the products loader, the CLI
   options, the form's lines controls, and tests. Demo 3.
3. C#: the same, plus `GET /api/products`, `lines` in the request and response, and tests.
   Demo 1 must still pass unchanged.
4. Rust: the same. Demo 2 must still pass unchanged.
5. Browser page: the lines controls and the quantity error text.
6. README: release 3 scope, dated measured results, all three demos, new screenshots.

Release 3 is done when `check-all.ps1` reports 66 out of 66 for each of Delphi, C# and Rust
on this machine, all three demos pass with exactly their expected failure sets, and CI is
green for C# and Rust on 66 out of 66.

## Left to the builder

- Internal structure within the "separate pricing unit composed by the credit check"
  approach.
- How each API finds `products.json` (next to `customers.json`, as the data file is found
  today).
- Visual layout of the lines controls within the existing screens, keeping the sketch's
  content.
- Column widths, truncation of long product names, and how the lines list looks when empty.
- What the typed total box shows the moment the first line is added (before Check), and how
  the checker reports `lines` when one side is `null` and the other an array.
- The wording of error `message` fields.

## Amendments

- 30 November 2026 (release 4): in CC-39..CC-51 every line gained `allocatedQuantity` (equal to `quantity`) and `shortQuantity` (0), and the catalogue gained stock.
  See `2026-11-30-stock-allocation-design.md`. Nothing else in this design changed.
