# Release 5: partial fulfilment (design)

Date: 3 December 2026. Status: written for Dmitry's review.
Builds on: `docs/superpowers/specs/2026-11-29-credit-check-design.md` (release 1),
`docs/superpowers/specs/2026-11-29-overdue-hold-design.md` (release 2),
`docs/superpowers/specs/2026-11-30-quantity-pricing-design.md` (release 3) and
`docs/superpowers/specs/2026-11-30-stock-allocation-design.md` (release 4). Everything they
specify still holds unless this document amends it.

## Intent

Release 5 is the fifth feature in the same three growing applications (Delphi, C#, Rust).
Release 4 held any order that asked for more than was in stock. That is right when the
customer wants everything together, but often they would rather take what is on the shelf
now and have the rest follow. Now the clerk can say so, per order: "ship what's in stock".
The goods that are there ship, the rest go on back order, and credit is checked against what
actually ships.

It shows the "add one feature, port it twice, prove parity" pattern a fifth time, and adds a
fifth failure demonstration, this time against Rust.

## Goals

- An optional per-order choice, `allowPartial`, made by the clerk on both screens and sent
  in the request.
- With it on, a lines order ships what release 4 allocated and back-orders what is short. The
  result says how much ships and how much is on back order, in money.
- With it on, credit is checked against the value that ships, not the whole order, and a
  shortage alone no longer holds the order while something can ship.
- With it off or absent, every result is exactly release 4's.
- The 76 existing cases kept and amended (dated), plus new partial cases, with expected
  results written down before code and implemented independently in Delphi, C# and Rust.
- A fifth failure demonstration ("credit checked against the whole order"), against Rust.

## Non-goals

- Saving orders, creating back-order records, or reserving stock. The check is still a
  question, not a transaction.
- Splitting an order into several shipments, dates, or deliveries; partial lines for typed
  totals.
- A customer-level setting ("this customer always accepts partial"). The choice is the
  clerk's, per order.
- Re-pricing what ships. Pricing stays on the quantity ordered (see Rules).
- Any change to how allocation works. The release 4 allocation walk is the only source of
  what ships.
- Order amendments (the next release).

## Anti-goals

- Any change to the decision, amounts, `holdReasons` or `reasonText` of the 76 existing
  cases, or of any request that does not set `allowPartial` to true.
- A partial order that gets round the overdue hold. Overdue invoices hold the order whatever
  ships.
- A result that depends on how the clerk split one product across lines (as in release 4).
- Any change to demos 1, 2 and 3's expected failure sets.
- The same anti-goals as before: no drifting ports, no workplace material, Gmail identity
  only, repository private until Dmitry approves publication.

## Approaches considered

**Who decides that an order may ship in part** (Dmitry chose):

1. **The clerk, per order (chosen).** An optional `allowPartial` flag on the request and a
   "Ship what's in stock" checkbox on both screens. Nothing in the data changes, and every
   existing request means what it meant.
2. A setting on each customer. Rejected: it changes the synthetic customer data and the
   meaning of existing cases, and the clerk cannot override it for one order.
3. Always ship what is in stock. Rejected: it changes the result of every release 4 stock
   case and removes the "hold the order" behaviour Dmitry chose in release 4.

**What credit is checked against when partial is allowed** (Dmitry chose):

1. **What ships (chosen).** The back order is not invoiced until it ships, so only the
   shipped value is checked against available credit now.
2. The whole order. Rejected: a partial order would be held for credit it does not yet use.
   This rejected rule is exactly what demo 5 plants as the bug.

**Builder's calls, recorded here:**

- The request flag is a JSON boolean, `allowPartial`. It is optional; absent means false.
  It is allowed only with `lines`. A typed total has no lines to part-ship.
- The success body grows to 18 fields: `shipTotalCents` and `backOrderTotalCents` are
  appended after `lines`, so no existing field moves. Both are `null` unless `allowPartial`
  is true on a lines order. Lines keep their 9 fields; `allocatedQuantity` and
  `shortQuantity` already say what ships per line.
- `orderTotalCents` stays the whole order's value, as in release 4.
- What ships is priced at the break the whole ordered quantity reached (the quoted price).
  Re-pricing a short shipment at a lower break would surprise the customer and couple
  pricing to stock.
- **"Partial applies"** only when `allowPartial` is true, something ships (some line has
  `allocatedQuantity` above 0) and something is short (some line has `shortQuantity` above
  0). In every other case the decision, reason code, shortfall, hold reasons and clerk text
  are exactly release 4's; only the two new fields are filled. So:
  - nothing short: the order ships whole, and reads as any approved or held order did;
  - nothing ships: there is nothing to part-ship, so it is held for stock as in release 4,
    with credit checked against the whole order.
- The fifth demonstration runs against Rust, continuing the rotation (C#, Rust, Delphi, C#,
  Rust).
- The new cases use C002 and C006 only, and no combined quantity exactly at a break other
  than the first, so demos 1, 2 and 3 keep their expected failure sets.

## Rules

### Request

`allowPartial` is optional. When present it must be a JSON `true` or `false`; anything else
(a string, a number, `null`) is `400 INVALID_REQUEST`. When present together with
`orderTotal` (either value) it is `400 INVALID_REQUEST`. The `INVALID_REQUEST` message gains
a clause for it (exact text fixed by the plan, identical in C# and Rust). These are API unit
tests, not shared cases, because the command line cannot express them (see Delphi command
line).

### Amounts

After pricing and allocation (both unchanged), for a lines order with `allowPartial` true:

- `shipTotalCents` = sum over lines of `allocatedQuantity × unitPriceCents`;
- `backOrderTotalCents` = sum over lines of `shortQuantity × unitPriceCents`.

They add up to `orderTotalCents` (each line total is `quantity × unitPriceCents`). Otherwise
both are `null`.

### Decision and reasons when partial applies (amends release 4)

When partial applies (see Builder's calls):

- The **credit amount** is `shipTotalCents` instead of `orderTotalCents`.
- `holdReasons`:
  1. `OVERDUE_INVOICE` if `overdueCents > 0` (unchanged)
  2. `EXCEEDS_AVAILABLE_CREDIT` if the credit amount is greater than available credit
  3. `INSUFFICIENT_STOCK` is never added: the short lines are the back order, not a hold.
- `decision` and `reasonCode` follow the release 2 rules unchanged.
- `shortfallCents` = credit amount − available credit when exceeded, else 0.

When partial does not apply, everything is release 4's, with the order total as the credit
amount.

**Pinned for demo 5:** in Rust, the choice of credit amount is one line, of the form
`let credit_cents = if partial { ship_total_cents } else { order_total_cents };` (exact text
fixed by the plan, then never changed), and it occurs exactly once in `rust/src/rules.rs`.

### Clerk text when partial applies (amends release 4)

Sentence order: overdue, credit, back order, pending (there is no stock sentence).

| Sentence | Text |
|---|---|
| Overdue | unchanged |
| Credit exceeded, no earlier sentence | `Held: the shipment exceeds available credit of {available} by {shortfall}.` |
| Credit exceeded, after the overdue sentence | `It also exceeds available credit of {available} by {shortfall}.` (unchanged) |
| Approved | `Approved: ships {ship} now, within available credit of {available}.` |
| Back order (always, when partial applies) | `{backorder} on back order.` |
| Pending | unchanged: closes any hold with pending payments above 0 |

`{ship}` and `{backorder}` are `shipTotalCents` and `backOrderTotalCents` in the existing
money format.

Example: `Approved: ships $540.00 now, within available credit of $3,000.00. $9.00 on back order.`

No shared case can reach the pending sentence after a back-order sentence without changing
demo 1's expected failures, so each implementation covers it in its own unit tests: a partial
order for C001 held for credit reads `Held: the shipment exceeds … . {backorder} on back order. $700.00 in pending payments not yet counted.`

### Validation order

Unchanged, with the new `allowPartial` checks part of the request-shape check. Partial is
never an error: every 400 and 404 of release 4 still wins.

## API contract changes (C# and Rust, identical)

- `POST /api/credit-checks` request: optional boolean `allowPartial`, only with `lines`.
- Success body: 18 fields; `shipTotalCents` and `backOrderTotalCents` (integer or `null`)
  after `lines`:

```json
{ "...": "the 16 release 4 fields, lines last",
  "shipTotalCents": 54000, "backOrderTotalCents": 900 }
```

- `GET /api/products` and `GET /api/customers`: unchanged.

### Delphi command line

A new switch, `--allow-partial`, valid only with at least one `--line`. Given with a typed
total it is a bad argument (exit 1, as every other argument error). Its JSON output carries
the two new fields, `null` when not set.

## Screens

- **Both screens:** a "Ship what's in stock" checkbox beside Check, unchecked by default,
  enabled only while the order has at least one line. Changing it clears the result and the
  priced, allocated and short columns, as any other change to the order does. Removing the
  last line unchecks and disables it.
- **Result:** when the two new amounts are not `null`, the result also shows
  `Ships {ship} · Back order {backorder}` under the available credit. The decision and the
  full `reasonText` show the rest. Neither screen computes either amount itself.

```
│ ┌ Product ─────────────── Qty  Priced as  Unit   Break  Line    Alloc  Short ┐ │
│ │ P006 Commercial ice m…    2       2  $1,800.00   1+ $3,600.00    0      2  │ │
│ │ P001 Crushed tomatoes…   60      60     $9.00   50+  $540.00    60      0  │ │
│ └──────────────────────────────────────────────────────────────────────────┘ │
│ Order total 4140.00   As of 2026-12-01   [x] Ship what's in stock   [Check]   │
│ Available credit $3,000.00   APPROVE                                          │
│ Ships $540.00 · Back order $3,600.00                                          │
│ Approved: ships $540.00 now, within available credit of $3,000.00.            │
│ $3,600.00 on back order.                                                      │
```

## Synthetic data

Unchanged. The release 4 catalogue (P001 to P006 with their stock) and customers serve every
new case.

## Shared cases (`spec/credit-check-cases.json`)

### Dated amendment to the existing cases (3 December 2026, release 5)

- `amendments` gains a fourth entry:
  `{"date": "2026-12-03", "release": 5, "summary": "Every 200 body in CC-01..CC-75 gains shipTotalCents null and backOrderTotalCents null after lines; decisions, amounts, holdReasons and reasonText unchanged. CC-77..CC-87 added."}`
- Every existing 200 body gains `"shipTotalCents": null, "backOrderTotalCents": null` after
  `lines`. Nothing else changes. Error cases are untouched.
- The release 4 design gets a short dated "Amendments" section pointing here. Nothing else in
  it is edited.

### New successful cases

All use customer C002 (limit 300000, owed 0, pending 0, available 300000) and `asOfDate`
2026-12-01, except CC-83 and CC-86, which use C006 as of 2027-01-15 as CC-73 does (limit
100000, owed 120000, available -20000, overdue 120000, oldest INV-6001 at 64 days, pending
0). "partial" means `"allowPartial": true`; "false" means `"allowPartial": false`.

| Case | Lines (product: quantity) | allowPartial | orderTotalCents | Allocated / short per line | ship / back order |
|---|---|---|---|---|---|
| CC-77 short line, partial | P001: "61" | partial | 54900 | 60/1 | 54000 / 900 |
| CC-78 nothing short, partial | P001: "60" | partial | 54000 | 60/0 | 54000 / 0 |
| CC-79 the shipment fits, the order does not | P006: "2", P001: "60" | partial | 414000 | 0/2, 60/0 | 54000 / 360000 |
| CC-80 the same order, partial off | P006: "2", P001: "60" | false | 414000 | 0/2, 60/0 | null / null |
| CC-81 the shipment is over credit | P004: "6" | partial | 1380000 | 4/2 | 920000 / 460000 |
| CC-82 nothing ships | P006: "1" | partial | 180000 | 0/1 | 0 / 180000 |
| CC-83 overdue, partial | P001: "61" (C006) | partial | 54900 | 60/1 | 54000 / 900 |
| CC-84 split lines, partial | P001: "40", P001: "21" | partial | 54900 | 40/0, 20/1 | 54000 / 900 |
| CC-85 short line, partial off | P001: "61" | false | 54900 | 60/1 | null / null |
| CC-86 nothing ships, overdue | P006: "1" (C006) | partial | 180000 | 0/1 | 0 / 180000 |

Prices: P001 lines all price at the 50 break ($9.00); combined quantities are 60 or 61.
P006 is $1,800.00. P004 at 6 prices at the 5 break ($2,300.00). Priced quantities: P001 61 in
CC-77, CC-83, CC-84 and CC-85; 60 in CC-78, CC-79 and CC-80. Everything else prices as its own
quantity.

Decision, reason code, shortfall, hold reasons and text:
- CC-77, CC-84: approve, `WITHIN_AVAILABLE_CREDIT`, shortfall 0, `[]`,
  `Approved: ships $540.00 now, within available credit of $3,000.00. $9.00 on back order.`
- CC-78: approve, `WITHIN_AVAILABLE_CREDIT`, shortfall 0, `[]`,
  `Approved: order is within available credit of $3,000.00.` (as CC-67)
- CC-79: approve, `WITHIN_AVAILABLE_CREDIT`, shortfall 0, `[]`,
  `Approved: ships $540.00 now, within available credit of $3,000.00. $3,600.00 on back order.`
- CC-80: hold, `EXCEEDS_AVAILABLE_CREDIT`, shortfall 114000,
  `[EXCEEDS_AVAILABLE_CREDIT, INSUFFICIENT_STOCK]`,
  `Held: order exceeds available credit of $3,000.00 by $1,140.00. There is also not enough stock of P006 (2 ordered, 0 available).`
- CC-81: hold, `EXCEEDS_AVAILABLE_CREDIT`, shortfall 620000, `[EXCEEDS_AVAILABLE_CREDIT]`,
  `Held: the shipment exceeds available credit of $3,000.00 by $6,200.00. $4,600.00 on back order.`
- CC-82: hold, `INSUFFICIENT_STOCK`, shortfall 0, `[INSUFFICIENT_STOCK]`,
  `Held: not enough stock of P006 (1 ordered, 0 available).` (as CC-71)
- CC-83: hold, `OVERDUE_INVOICE`, shortfall 74000, `[OVERDUE_INVOICE, EXCEEDS_AVAILABLE_CREDIT]`,
  `Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $740.00. $9.00 on back order.`
- CC-85: as CC-68 (hold, `INSUFFICIENT_STOCK`, shortfall 0), new fields null.
- CC-86: as CC-73 (hold, `OVERDUE_INVOICE`, shortfall 200000, all three reasons, CC-73's
  text), with ship 0 and back order 180000.
- All except CC-83 and CC-86: overdue 0, oldest fields null.

### New error case

| Case | Lines | Other | Status | error.code |
|---|---|---|---|---|
| CC-87 unknown customer, partial | P001: "61" | customer C999, partial | 404 | CUSTOMER_NOT_FOUND |

That makes 87 cases in total: 55 successful and 32 errors.

What the new cases pin:
- CC-77 and CC-78 are the boundary of "something short": one unit short ships in part, none
  short reads as before.
- CC-79 and CC-80 are the same order with partial on and off: credit checked against what
  ships approves it, against the whole order holds it.
- CC-81 is a shipment that is itself over credit, priced at the quoted break.
- CC-82 and CC-86 are "nothing ships": release 4's result, plus the two amounts.
- CC-83 shows overdue still holds a partial order, with the "It also" credit sentence and the
  back-order sentence after it.
- CC-84 shows a split product ships in part exactly as one line would.
- CC-85 shows `allowPartial: false` is the same as leaving it out.
- CC-87 shows partial never beats a validation error.

## Failure demonstrations

### Demos 1, 2 and 3 (existing)

Unchanged, with the same expected failure sets. The new cases use C002 and C006 (no
payments, and a C006 history demo 2 already leaves alone) and no combined quantity exactly at
a break other than the first. The amended bodies gain the same two null fields on both sides
of every comparison.

### Demo 4 (existing, C#): dated amendment

Under the demo 4 bug (each line allocated from the full stock), CC-84's second line is
wholly allocated, nothing is short, partial no longer applies, and the text falls back to the
plain approve. So `spec/demo-full-stock-per-line-expected.json` gains CC-84 with
`lines[1].allocatedQuantity`, `lines[1].shortQuantity`, `shipTotalCents`,
`backOrderTotalCents` and `reasonText`, under a dated amendment note in the README's demo
section. Its other three cases are unchanged.

### Demo 5 (new, Rust): credit checked against the whole order

`scripts/demo-whole-order-credit-bug.ps1` (port 5196) copies the Rust crate to a scratch
folder. In `rules.rs` it changes the pinned credit-amount line so it always uses
`order_total_cents`, and stops unless that line occurs exactly once. It builds (`--locked`)
and starts the API from the copy, runs the checker against it, and passes only if the
failures equal `spec/demo-whole-order-credit-expected.json` exactly. It deletes the copy and
stops the API in a `finally`.

Under the bug, partial still ships and back-orders the same goods, but credit is checked
against the whole order. Exactly these 3 cases fail:

| Case | Fields that differ under the bug |
|---|---|
| CC-79 | decision, reasonCode, reasonText, shortfallCents (114000), holdReasons |
| CC-81 | reasonText (by $10,800.00), shortfallCents (1080000) |
| CC-83 | reasonText (by $749.00), shortfallCents (74900) |

CC-77 and CC-84 are unaffected (the whole order is within credit too); CC-78, CC-82 and CC-86
are unaffected because partial does not apply.

## Checks and scripts

- `check.ps1`: forwards `allowPartial` to the API exactly as the case holds it (true or
  false), and passes `--allow-partial` to the Delphi command line when it is true. Nested
  comparison already handles the new top-level fields.
- Its self-test (`scripts/tests/test-check.ps1`) moves in the same commit as the cases file:
  the clean run reports 87/87, the type guard covers 55 success bodies with 18 fields, and
  `shipTotalCents` and `backOrderTotalCents` are written as a named exception to its "every
  `*Cents` field is an integer" rule: an integer or `null`.
- The self-test's fake command line (`scripts/tests/fake-cli.ps1`) moves in the same commit:
  it accepts `--allow-partial` as a switch (today any unknown argument is taken as
  positional), and matches a case on `allowPartial` as well as customer, lines and as-of date
  (otherwise CC-77, CC-82, CC-84 and CC-86 would match CC-68, CC-71, CC-69 and CC-73).
- `check-all.ps1` runs demo 5 after demos 1 to 4, and adds port 5196 to its "port must be
  free" checks.
- CI's workflow file needs no change.

## Build order and done

1. Cases and checker: the amendment to every existing 200 body, the 11 new cases, demo 4's
   amended expectation file, demo 5's expectation file, the release 4 design's Amendments
   note, `check.ps1`'s forwarding, and the self-test. This commit leaves all three
   implementations failing the amended cases until they catch up; the self-test stays green.
2. Delphi: rules (amounts, "partial applies", credit amount, clerk text), the command line
   switch, JSON output, the form's checkbox and result line, and tests. Demo 3 (which runs
   the Delphi command line) must still pass unchanged.
3. C#: the same, plus request parsing and its unit tests. Demos 1 and 4 must pass with their
   (amended) expected sets.
4. Rust: the same, with the pinned line. Demo 5. Demo 2 must still pass unchanged.

Growing the body to 18 fields breaks these existing unit tests, which move to 18 in the
same task as the code that adds the fields (no Delphi test counts fields):
- C# `ApiTests.cs`: `OverdueAndOverLimitGivesSixteenFieldsAndBothReasons`,
  `ApproveWritesExplicitNullOldestOverdueInvoice`, `LinesOrderGivesSixteenFieldsAndNineFieldLines`;
  `CreditRulesTests.cs`: `ResultSerializesSixteenCamelCaseKeysWithExplicitNulls`.
- Rust `src/rules.rs`: `result_serializes_exactly_the_sixteen_contract_fields`;
  `tests/api.rs`: `overdue_and_over_limit_gives_sixteen_fields_and_both_reasons`,
  `approve_writes_explicit_null_oldest_overdue_invoice`, `cc46_two_lines_over_http`.
5. Browser page: the checkbox and the result line.
6. README: release 5 scope, dated measured results, all five demos, new screenshots.

Release 5 is done when `check-all.ps1` reports 87 out of 87 for each of Delphi, C# and Rust
on this machine, all five demos pass with exactly their expected failure sets, and CI is
green for C# and Rust on 87 out of 87.

## Left to the builder

- Internal structure: where the amounts and "partial applies" are computed, as long as the
  credit check composes them and allocation stays unchanged.
- The exact text of the pinned Rust line and of the extended `INVALID_REQUEST` message (fixed
  in the plan, then never changed).
- Checkbox placement and the result line's styling, keeping the sketch's content.
- How the Delphi command line reports `--allow-partial` given with a typed total, within the
  existing exit 1 convention.

## Amendments

- 3 December 2026 (release 6): every 200 body in the shared cases gained `originalTotalCents` and
  `amendmentDeltaCents` (both `null` here) after `backOrderTotalCents`. See
  `2026-12-03-order-amendments-design.md`.
