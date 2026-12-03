# Release 6: order amendments (design)

Date: 3 December 2026. Status: direction picked by Claude at Dmitry's request ("pick a
direction and go").
Builds on: `docs/superpowers/specs/2026-11-29-credit-check-design.md` (release 1),
`docs/superpowers/specs/2026-11-29-overdue-hold-design.md` (release 2),
`docs/superpowers/specs/2026-11-30-quantity-pricing-design.md` (release 3),
`docs/superpowers/specs/2026-11-30-stock-allocation-design.md` (release 4) and
`docs/superpowers/specs/2026-12-03-partial-fulfilment-design.md` (release 5). Everything they
specify still holds unless this document amends it.

## Intent

Release 6 is the sixth feature in the same three growing applications (Delphi, C#, Rust).
Customers change orders after placing them: fewer cartons of one thing, one line dropped,
something swapped. Today the clerk can only re-check the changed order from scratch, so a
customer who has since gone over their limit, or fallen overdue, has a simple cut to an
order held, even though the cut only lowers what they owe. Now the clerk can check an
amendment: the request carries the order as it was placed alongside the order as it is now.
An amendment that only takes things away is approved as it stands; any other amendment is
checked as a fresh order, and the result says how much the amendment adds or takes off.

It shows the "add one feature, port it twice, prove parity" pattern a sixth time, and adds a
sixth failure demonstration, this time against Delphi.

## Goals

- An optional `originalLines` array on a lines request: the order as it was placed, in the
  same shape as `lines`.
- The result gives the original order's value and the change, in money.
- An amendment that only reduces the order (see Rules) is approved, whatever a fresh check
  would say about overdue invoices, credit or stock.
- Any other amendment is checked exactly as a fresh order, and its clerk text ends with what
  the amendment adds or takes off.
- Without `originalLines`, every result is exactly release 5's.
- The 87 existing cases kept and amended (dated), plus new amendment cases, with expected
  results written down before code and implemented independently in Delphi, C# and Rust.
- A sixth failure demonstration ("a reduction judged on quantities only"), against Delphi.

## Non-goals

- Saving orders, order numbers, or looking an original order up. Nothing is stored: the
  check is still a question, not a transaction. The database the release 1 design deferred
  is still deferred, to the first release that saves something.
- Checking that `originalLines` really is an order that was accepted. The clerk supplies it;
  the check trusts it. Verifying it needs stored orders (above).
- Amending typed totals. A typed total has no lines to compare.
- Checking only the change against credit. Available credit in this model does not count
  open orders, so the whole amended order is what a fresh check measures (see Approaches).
- Reserving or releasing stock for the original order.
- Any change to pricing, allocation or partial fulfilment.

## Anti-goals

- Any change to the decision, amounts, `holdReasons` or `reasonText` of the 87 existing
  cases, or of any request without `originalLines`.
- An amendment that adds anything (more of a product, a new product, or a higher total) and
  gets round a hold. Only a pure reduction skips the checks.
- A result that depends on how the clerk split one product across lines, in either the
  original or the amended order.
- Any change to demos 1 to 5's expected failure sets.
- The same anti-goals as before: no drifting ports, no workplace material, Gmail identity
  only, repository private until Dmitry approves publication.

## Approaches considered

Dmitry asked Claude to pick the direction. These are the approaches weighed and the pick.

**Where the original order comes from:**

1. **In the request, beside the amended lines (picked).** Stateless, like every earlier
   release. Each stack only learns to price a second list of lines and compare the two.
2. Saved orders with ids, amended by id. Rejected for now: it needs a database, order
   numbering and persistence in all three stacks, which is a release of its own (saving
   orders) rather than amendments. This release's rules carry over unchanged once orders are
   saved: the stored order simply becomes the original lines.
3. A typed "original total" only. Rejected: without the original lines there is no way to
   tell a reduction from a swap, which is the heart of the rule.

**What an amendment is checked against:**

1. **A pure reduction is approved as it stands; anything else is a fresh check (picked).**
   Cutting an order can only lower what the customer owes, so holding it helps nobody. Any
   addition is new exposure, and the safe check for new exposure is the full one.
2. Check only the change (the delta) against available credit. Rejected: available credit
   does not count open orders here, so the original order was never "using" credit and the
   delta would under-check.
3. Always a fresh check, with the delta only reported. Rejected: it keeps the very problem
   this release exists to solve (a cut held for an old overdue invoice).

**Builder's calls, recorded here:**

- The request field is `originalLines`, a JSON array of 1 to 100 objects with string
  `productId` and `quantity`, exactly like `lines`. It is optional, allowed only with
  `lines`, and `null` is not allowed (as with `allowPartial`).
- Original lines are priced by the release 3 rules (combined quantity per product, the break
  the combined quantity reaches). They are not allocated against stock and do not appear in
  the result; only their total does.
- The success body grows to 20 fields: `originalTotalCents` and `amendmentDeltaCents` are
  appended after `backOrderTotalCents`, so no existing field moves. Both are `null` unless
  `originalLines` was sent.
- "Reduces" compares combined quantities per product, so splitting a product across lines
  never matters (anti-goals).
- A reduction also needs the amended total to be no higher than the original. Losing a price
  break can make fewer cartons cost more (48 of P001 cost more than 55); that is an addition
  in money and gets a fresh check. Dropping this condition is exactly what demo 6 plants as
  the bug.
- A reduction skips overdue, credit and stock, but the result still reports every fact a
  fresh check reports: overdue amounts, available credit, lines with allocation, and the
  partial amounts. Only the decision, reason, shortfall, hold reasons and text differ.
- The sixth demonstration runs against Delphi, continuing the rotation (C#, Rust, Delphi, C#,
  Rust, Delphi).
- The new cases use C002 and C006 only, no combined quantity (amended or original) exactly at
  a break other than the first, and no amended order that splits a short product, so demos 1
  to 5 keep their expected failure sets.

## Rules

### Request

`originalLines` is optional. When present it must be an array of 1 to 100 objects, each with
a string `productId` and a string `quantity`; anything else (including `null` and `[]`) is
`400 INVALID_REQUEST`. When present together with `orderTotal` it is `400 INVALID_REQUEST`.
The `INVALID_REQUEST` message becomes, in C# and Rust alike:

`Body must be a JSON object with a string customerId, exactly one of a string orderTotal or a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate, an optional boolean allowPartial (with lines only), and an optional originalLines array of the same shape as lines (with lines only).`

These are API unit tests, not shared cases, because the command line cannot express them
(see Delphi command line).

### Validation order (amends release 3)

1. Request shape (`INVALID_REQUEST`, API only).
2. `lines`, as in release 3 (`INVALID_QUANTITY`, `UNKNOWN_PRODUCT`, and
   `INVALID_ORDER_TOTAL` when the priced total is above the release 1 maximum).
3. `originalLines`, by the same rules and codes. The first bad original line wins, quantity
   before product, and a combined original quantity above 9999 is `INVALID_QUANTITY`. The
   `message` stays free text and is not compared (release 3), but it must say the line is an
   original line and give its 1-based number, so the clerk can tell which list is wrong.
4. `asOfDate`, then the customer, as before.

An amendment is never an error in itself: every 400 and 404 of release 5 still wins.

### Amounts

For a lines order with `originalLines`:

- `originalTotalCents` = the sum of the original lines' line totals, priced as above;
- `amendmentDeltaCents` = `orderTotalCents` − `originalTotalCents` (negative for a cut).

Otherwise both are `null`. `orderTotalCents` stays the amended order's value.

### Reduces

The amendment **reduces** the order when all three hold:

1. for every product in the amended lines, its combined amended quantity is no more than its
   combined original quantity (a product not in the original counts as 0 original);
2. at least one product's combined amended quantity is strictly less than its original (a
   product dropped entirely counts as 0 amended);
3. `orderTotalCents` ≤ `originalTotalCents`.

**Pinned for demo 6:** in Delphi, the final decision combines the quantity test and the total
test on one line, of the form
`Reduces := QuantitiesReduce and (AmendedTotalCents <= OriginalTotalCents);` (exact text
fixed by the plan, then never changed), and it occurs exactly once in
`delphi/src/CreditRules.pas`.

### Decision and reasons when the amendment reduces

- `decision` approve, `reasonCode` `AMENDMENT_REDUCES_ORDER` (new), `shortfallCents` 0,
  `holdReasons` `[]`.
- Everything else is computed as for a fresh check: overdue fields, available credit,
  lines with allocation, and `shipTotalCents` / `backOrderTotalCents` when `allowPartial` is
  true.
- Clerk text, in order:
  1. `Approved: the amendment only reduces the order, from {original} to {amended}.`
  2. `{backorder} on back order.` when partial applies (release 5's meaning: `allowPartial`
     true, something ships, something short).

  There is no overdue, credit, stock, pending or amendment sentence.

### Decision and reasons when it does not

Exactly release 5's decision, reason code, shortfall, hold reasons and text, then one final
sentence, after the pending sentence:

| amendmentDeltaCents | Final sentence |
|---|---|
| above 0 | `The amendment adds {delta}.` |
| below 0 | `The amendment takes off {amount}.` (`{amount}` is the delta without its sign) |
| 0 | `The amendment leaves the total unchanged.` |

Sentence order is therefore: overdue, credit, stock, back order, pending, amendment. Money
is in the existing format.

No shared case can reach the amendment sentence after a pending sentence without changing
demo 1's expected failures, so each implementation covers it in its own unit tests: an
amendment for C001 that adds to an order held for credit reads
`Held: order exceeds available credit of … by … . $700.00 in pending payments not yet counted. The amendment adds {delta}.`

## API contract changes (C# and Rust, identical)

- `POST /api/credit-checks` request: optional `originalLines` array, only with `lines`.
- Success body: 20 fields; `originalTotalCents` and `amendmentDeltaCents` (integer or
  `null`) after `backOrderTotalCents`:

```json
{ "...": "the 18 release 5 fields, backOrderTotalCents last",
  "originalTotalCents": 31500, "amendmentDeltaCents": -10500 }
```

- New `reasonCode` value `AMENDMENT_REDUCES_ORDER` (decision approve).
- `GET /api/products` and `GET /api/customers`: unchanged.

### Delphi command line

A new repeatable option, `--original-line <productId> <quantity>`, given after the `--line`
options, each taking the next two arguments verbatim (as `--line` does), at most 100. Given
without any `--line` (a typed total) it is a bad argument: exit 1, as every other argument
error. `INVALID_QUANTITY` and `UNKNOWN_PRODUCT` on an original line exit 2, as on a line. Its
JSON output carries the two new fields, `null` when there are no original lines.

## Screens

- **Both screens:** a "Start amendment" button beside the lines, enabled while the order has
  at least one line and no amendment is in progress. It takes the current lines as the
  original order, shows `Amending an order of N lines` (N the number of original lines;
  "1 line" in the singular), and swaps itself for "Cancel amendment". The clerk then edits
  the lines as usual, and Check sends both. "Cancel amendment" drops the original lines.
  Starting or cancelling clears the result, as any change to the order does. Changing the
  customer cancels the amendment.
- **Result:** when the two new amounts are not `null`, the result also shows
  `Original {original} · Change {change}` under the available credit (below the release 5
  shipment line when both show), where `{change}` is the delta with a sign: `+$9.00`,
  `-$54.03`, or `$0.00`. Neither screen computes either amount itself.

```
│ Amending an order of 1 line                             [Cancel amendment]  │
│ ┌ Product ─────────────── Qty  Priced as  Unit   Break  Line    Alloc  Short ┐ │
│ │ P005 Walk-in cool room…   1       1  $5,000.00   1+ $5,000.00    1      0  │ │
│ └──────────────────────────────────────────────────────────────────────────┘ │
│ Order total 5000.00   As of 2026-12-01   [ ] Ship what's in stock   [Check]   │
│ Available credit $3,000.00   APPROVE                                          │
│ Original $10,000.00 · Change -$5,000.00                                       │
│ Approved: the amendment only reduces the order, from $10,000.00 to $5,000.00. │
```

## Synthetic data

Unchanged. The release 4 catalogue (P001 to P006 with their stock) and customers serve every
new case.

## Shared cases (`spec/credit-check-cases.json`)

### Dated amendment to the existing cases (3 December 2026, release 6)

- `amendments` gains a fifth entry:
  `{"date": "2026-12-03", "release": 6, "summary": "Every 200 body in CC-01..CC-86 gains originalTotalCents null and amendmentDeltaCents null after backOrderTotalCents; decisions, amounts, holdReasons and reasonText unchanged. CC-88..CC-102 added."}`
- Every existing 200 body gains `"originalTotalCents": null, "amendmentDeltaCents": null`
  after `backOrderTotalCents`. Nothing else changes. Error cases are untouched.
- The release 5 design gets a short dated "Amendments" section pointing here. Nothing else in
  it is edited.

### New successful cases

All use customer C002 (limit 300000, owed 0, pending 0, available 300000) and `asOfDate`
2026-12-01, except CC-93 and CC-94, which use C006 as of 2027-01-15 as CC-73 does (limit
100000, owed 120000, available -20000, overdue 120000, oldest INV-6001 at 64 days, pending
0). None sets `allowPartial` except CC-99 (true).

| Case | Original lines | Amended lines | original / amended / delta | Reduces |
|---|---|---|---|---|
| CC-88 a cut | P001: "30" | P001: "20" | 31500 / 21000 / -10500 | yes |
| CC-89 an addition | P001: "20" | P001: "30" | 21000 / 31500 / 10500 | no |
| CC-90 fewer cartons, higher total | P001: "55" | P001: "48" | 49500 / 50400 / 900 | no (total) |
| CC-91 fewer cartons, over credit | P005: "1", P002: "26" | P005: "1", P002: "24" | 552000 / 564800 / 12800 | no (total) |
| CC-92 a cut that a fresh check would hold | P005: "2" | P005: "1" | 1000000 / 500000 / -500000 | yes |
| CC-93 a cut while overdue | P001: "30" (C006) | P001: "20" | 31500 / 21000 / -10500 | yes |
| CC-94 an addition while overdue | P001: "20" (C006) | P001: "30" | 21000 / 31500 / 10500 | no |
| CC-95 a swap that costs less | P002: "4" | P003: "3" | 11400 / 5997 / -5403 | no (new product) |
| CC-96 no change | P001: "20" | P001: "20" | 21000 / 21000 / 0 | no (nothing less) |
| CC-97 a line dropped | P001: "20", P003: "5" | P001: "20" | 30995 / 21000 / -9995 | yes |
| CC-98 split original, combined | P001: "16", P001: "14" | P001: "27" | 31500 / 28350 / -3150 | yes |
| CC-99 a cut, partial | P001: "70" | P001: "61" (partial) | 63000 / 54900 / -8100 | yes |

Prices: P001 at 10 to 49 is $10.50, at 50 or more $9.00. P002 at 4 is $28.50, at 24 $27.00, at
26 $20.00. P003 is $19.99, P005 $5,000.00. Lines (amended): allocated = quantity, short 0,
except CC-99 (allocated 60, short 1; ship 54000, back order 900). `shipTotalCents` and
`backOrderTotalCents` are `null` except in CC-99.

Decision, reason code, shortfall, hold reasons and text:
- CC-88: approve, `AMENDMENT_REDUCES_ORDER`, 0, `[]`,
  `Approved: the amendment only reduces the order, from $315.00 to $210.00.`
- CC-89: approve, `WITHIN_AVAILABLE_CREDIT`, 0, `[]`,
  `Approved: order is within available credit of $3,000.00. The amendment adds $105.00.`
- CC-90: approve, `WITHIN_AVAILABLE_CREDIT`, 0, `[]`,
  `Approved: order is within available credit of $3,000.00. The amendment adds $9.00.`
- CC-91: hold, `EXCEEDS_AVAILABLE_CREDIT`, 264800, `[EXCEEDS_AVAILABLE_CREDIT]`,
  `Held: order exceeds available credit of $3,000.00 by $2,648.00. The amendment adds $128.00.`
- CC-92: approve, `AMENDMENT_REDUCES_ORDER`, 0, `[]`,
  `Approved: the amendment only reduces the order, from $10,000.00 to $5,000.00.`
- CC-93: approve, `AMENDMENT_REDUCES_ORDER`, 0, `[]`,
  `Approved: the amendment only reduces the order, from $315.00 to $210.00.`
  Overdue fields as CC-73 (120000, INV-6001, 64).
- CC-94: hold, `OVERDUE_INVOICE`, 51500, `[OVERDUE_INVOICE, EXCEEDS_AVAILABLE_CREDIT]`,
  `Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $515.00. The amendment adds $105.00.`
- CC-95: approve, `WITHIN_AVAILABLE_CREDIT`, 0, `[]`,
  `Approved: order is within available credit of $3,000.00. The amendment takes off $54.03.`
- CC-96: approve, `WITHIN_AVAILABLE_CREDIT`, 0, `[]`,
  `Approved: order is within available credit of $3,000.00. The amendment leaves the total unchanged.`
- CC-97: approve, `AMENDMENT_REDUCES_ORDER`, 0, `[]`,
  `Approved: the amendment only reduces the order, from $309.95 to $210.00.`
- CC-98: approve, `AMENDMENT_REDUCES_ORDER`, 0, `[]`,
  `Approved: the amendment only reduces the order, from $315.00 to $283.50.`
- CC-99: approve, `AMENDMENT_REDUCES_ORDER`, 0, `[]`,
  `Approved: the amendment only reduces the order, from $630.00 to $549.00. $9.00 on back order.`
- All except CC-93 and CC-94: overdue 0, oldest fields null.

### New error cases

| Case | Lines | Original lines | Other | Status | error.code |
|---|---|---|---|---|---|
| CC-100 original lines checked before date | P001: "20" | P001: "0" | asOfDate `2026-02-30` | 400 | INVALID_QUANTITY |
| CC-101 original lines checked before customer | P001: "20" | P999: "1" | customer C999 | 400 | UNKNOWN_PRODUCT |
| CC-102 lines checked before original lines | P001: "0" | P999: "1" | | 400 | INVALID_QUANTITY |

Where the table gives no customer or date, the case uses C002 and 2026-12-01.

That makes 102 cases in total: 67 successful and 35 errors.

What the new cases pin:
- CC-88 and CC-89 are the same pair of orders in both directions: a cut is approved as a
  reduction, an addition is a fresh check with the "adds" sentence.
- CC-90 and CC-91 are cuts in cartons that cost more because a break is lost: not
  reductions. CC-91 is held, so a quantities-only rule would wrongly approve it.
- CC-92 and CC-93 are the point of the release: a cut approved although a fresh check would
  hold it, for credit and for an overdue invoice.
- CC-94 shows an addition does not get round the overdue hold, and where the amendment
  sentence goes after the overdue and credit sentences.
- CC-95 shows a cheaper swap is not a reduction (a new product), with the "takes off"
  sentence.
- CC-96 is "nothing less": not a reduction, with the "unchanged" sentence.
- CC-97 shows a dropped line counts as a cut.
- CC-98 shows the original order is judged on combined quantities.
- CC-99 shows the back-order sentence after the reduction sentence.
- CC-100 to CC-102 fix where original lines sit in the validation order.

## Failure demonstrations

### Demos 1 to 5 (existing)

Unchanged, with the same expected failure sets. The new cases use C002 and C006 only, no
combined quantity exactly at a break other than the first (so demo 3's off-by-one does not
reach them), no amended order that splits a short product (demo 4), and the only partial case
is a reduction, which skips the credit check (demo 5). The amended bodies gain the same two
null fields on both sides of every comparison.

### Demo 6 (new, Delphi): a reduction judged on quantities only

`scripts/demo-quantities-only-reduction-bug.ps1` (no port, like demo 3) copies the Delphi
sources to a scratch folder. In `CreditRules.pas` it changes the pinned "reduces" line so it
drops the total test, and stops unless that line occurs exactly once. It builds the command
line from the copy, runs the checker against it, and passes only if the failures equal
`spec/demo-quantities-only-reduction-expected.json` exactly. It deletes the copy in a
`finally`.

Under the bug, fewer cartons always count as a cut, even when they cost more. Exactly these
2 cases fail:

| Case | Fields that differ under the bug |
|---|---|
| CC-90 | reasonCode, reasonText |
| CC-91 | decision, reasonCode, reasonText, shortfallCents (0), holdReasons |

Every other amendment case is either a reduction under both rules (its total also falls) or
not a reduction under both (something is added or nothing is less).

## Checks and scripts

- `check.ps1`: forwards `originalLines` to the API exactly as the case holds it, and passes
  each original line to the Delphi command line as `--original-line <productId> <quantity>`
  after the `--line` options. Nested comparison already handles the new top-level fields.
- Its self-test (`scripts/tests/test-check.ps1`) moves in the same commit as the cases file:
  the clean run reports 102/102, the type guard covers 67 success bodies with 20 fields, and
  `originalTotalCents` and `amendmentDeltaCents` join the named exceptions to its "every
  `*Cents` field is an integer" rule: an integer or `null`.
- The self-test's fake command line (`scripts/tests/fake-cli.ps1`) moves in the same commit:
  it takes `--original-line` pairs, and matches a case on its original lines as well, both
  ways (a case without original lines matches only when none were passed; otherwise CC-88, CC-96 and CC-97, which share customer, amended lines and date, could not
  be told apart).
- `check-all.ps1` gains a step "Delphi CLI rejects --original-line with a typed total"
  (exit 1), and runs demo 6 after demos 1 to 5.
- CI's workflow file needs no change.

## Build order and done

1. Cases and checker: the amendment to every existing 200 body, the 15 new cases, demo 6's
   expectation file, the release 5 design's Amendments note, `check.ps1`'s forwarding, and
   the self-test. This commit leaves all three implementations failing the amended cases
   until they catch up; the self-test stays green.
2. Delphi: rules (original pricing, amounts, "reduces", the pinned line, clerk text), the
   command line option, JSON output, tests. Demo 3 must still pass unchanged; demo 6 is
   added here, since it runs against Delphi.
3. Delphi form: Start/Cancel amendment, the label, and the result line.
4. C#: the same rules, plus request parsing and its unit tests. Demos 1 and 4 must pass
   unchanged.
5. Rust: the same. Demos 2 and 5 must pass unchanged.
6. Browser page: Start/Cancel amendment, the label, and the result line.
7. README: release 6 scope, dated measured results, all six demos, new screenshots;
   `check-all.ps1` runs demo 6 and the new command line step.

Growing the body to 20 fields breaks the existing unit tests that count 18 fields or pin how
the body ends, and the new `INVALID_REQUEST` text breaks the tests that pin the old one; they
move in the same task as the code that changes them (the plan lists them by name).

Original lines are priced with each stack's existing pricing function, so no line that a demo
replaces (demos 1 to 5's hook lines) gains a second copy.

Release 6 is done when `check-all.ps1` reports 102 out of 102 for each of Delphi, C# and Rust
on this machine, all six demos pass with exactly their expected failure sets, and CI is green
for C# and Rust on 102 out of 102.

## Left to the builder

- Internal structure: where original pricing, the amounts and "reduces" are computed, as long
  as the credit check composes them and pricing, allocation and partial fulfilment stay
  unchanged.
- The exact text of the pinned Delphi line (fixed in the plan, then never changed).
- Button placement and the label's and result line's styling, keeping the sketch's content.
- How the Delphi command line reports `--original-line` given with a typed total, within the
  existing exit 1 convention.
