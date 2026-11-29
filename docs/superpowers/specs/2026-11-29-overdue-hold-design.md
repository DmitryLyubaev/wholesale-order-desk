# Release 2: overdue-invoice hold (design)

Date: 29 November 2026. Status: written for Dmitry's review.
Builds on: `docs/superpowers/specs/2026-11-29-credit-check-design.md` (release 1). Everything
release 1 specifies still holds unless this document amends it.

## Intent

Release 2 is the second feature in the same three growing applications (Delphi, C#, Rust).
It shows the "add one feature, port it twice, prove parity" pattern working a second time
on code that already exists.

The credit check gains a second reason to hold an order. A customer with an invoice more
than 30 days past due is held even when they have credit left. The clerk sees every reason
that applies at once.

## Goals

- An overdue rule, with expected results written down before code, implemented independently
  in Delphi, C# and Rust.
- Cleared payments allocated to invoices oldest first, so "overdue" means genuinely unpaid.
- Both hold reasons reported together when both apply.
- A fixed "as of" date on every check, so results never depend on the machine's clock.
- The release 1 cases kept and amended (dated), plus new overdue cases and the input cases
  held back from release 1.
- A second failure demonstration ("payments allocated newest first") against the Rust
  implementation, alongside release 1's C# demonstration.

## Non-goals

- Quantity pricing, stock allocation, partial fulfilment and order amendments (later
  releases).
- Recording which invoice a payment pays. Allocation is computed, not stored.
- A tolerance for small overdue amounts, configurable thresholds, credit-stop flags, or
  per-customer terms.
- Time zones or times of day. Dates are calendar dates only.

## Anti-goals

- Any change to release 1 decisions or clerk text for the release 1 cases. Those 21 cases
  must give the same decision, amounts and `reasonText` as before.
- Results that change depending on what day the checks are run.
- The same anti-goals as release 1: no floating-point money, no drifting ports, no workplace
  material, Gmail identity only, repository private until Dmitry approves publication.

## Approaches considered

**How a payment counts against overdue invoices** (Dmitry chose):

1. **Oldest invoice first (chosen).** Cleared payments pay off open invoices in due-date
   order. This is how debt ageing normally works. It needs no change to how payments are
   recorded, and it gives one clear answer every time.
2. Record which invoice each payment pays. More realistic, but it changes the data model and
   release 1's balance rule.
3. Ignore payments. Simplest, but it holds customers who have already paid.

**What the clerk sees when both reasons apply** (Dmitry chose):

1. **Show both reasons (chosen).** Keep one decision, add a `holdReasons` list, and put both
   sentences in `reasonText`. `reasonCode` stays as the first reason, so release 1 clients
   keep working.
2. One reason wins (overdue first). No contract change, but the clerk fixes one problem and
   then hits the second.
3. Separate credit and overdue decisions. Most explicit, but a bigger contract and screen
   change.

**Where the overdue logic lives in each codebase** (builder's call, recorded here):

1. **A separate overdue rules unit or module per language, composed by the existing credit
   check (chosen).** This keeps release 1's rule code readable, gives the overdue rule its
   own tests, and shows how later features slot in.
2. Inline the rule into the existing credit check function. Fewer files, but one function
   grows with every feature.
3. A generic "rule pipeline" abstraction. Rejected for now: two rules don't justify it.

## Rules

Everything from release 1 still applies (whole cents, order-total grammar, balance owed,
available credit, money formatting). The following is added or changed.

### Due dates and the as-of date

- Every invoice has a `dueDate` (`YYYY-MM-DD`). A missing or invalid `dueDate` in the data
  file is a load error, just like an unknown status.
- Every check has an **as-of date** (`asOfDate`, `YYYY-MM-DD`). If the request leaves it out,
  the server uses its own local calendar date. The checks always set it, except for one case
  whose answer does not depend on the date.
- **Date grammar:** exactly `^[0-9]{4}-[0-9]{2}-[0-9]{2}$` with ASCII digits, and it must be
  a real Gregorian date with year ≥ 1. `2028-02-29` is valid, while `2027-02-29`,
  `2026-02-30`, `2026-12-1` and `""` are invalid.
- **Days past due** = the whole number of calendar days from `dueDate` to `asOfDate`. It is
  negative or zero when the invoice is not yet due.

### Allocation (oldest first)

1. **Cleared total** = sum of `cleared` payments. This is the same total release 1 subtracts
   for balance owed, and it is computed in one place in each implementation, so the
   balance-owed rule and allocation can never disagree. Pending payments are not included.
2. Take the `open` invoices. Cancelled invoices are ignored, as before. Sort them by
   `dueDate` ascending, then by `id` ascending (ordinal string comparison). Invoice ids are
   ASCII in this release; the tie-break order for non-ASCII ids is unspecified.
3. Walk the sorted list. Each invoice absorbs `min(remaining cleared, amount)`, and the
   remainder carries on to the next invoice.
4. An invoice's **unpaid amount** is its amount minus what it absorbed.

Cleared payments beyond the total of the open invoices (a customer in credit) simply leave
every invoice fully paid.

### Overdue

- An invoice is **overdue** when its unpaid amount is above 0 **and** its days past due is
  **more than 30**. So 30 days does not hold and 31 days does.
- `overdueCents` = the sum of the unpaid amounts of the overdue invoices.
- The **oldest overdue invoice** is the overdue invoice with the earliest `dueDate`, with
  ties broken by `id` ascending. `oldestOverdueInvoiceId` and `oldestOverdueDays` describe
  it. Both are `null` when nothing is overdue.
- That choice is made separately from the allocation walk: "oldest" means oldest, whatever
  order payments were applied in. The code that picks it must not share the allocation's
  sort line, because demo 2 edits that line. This was settled during the design review as
  the builder's call.

### Decision and reasons

- `holdReasons` is an ordered list:
  1. `OVERDUE_INVOICE` if `overdueCents > 0`
  2. `EXCEEDS_AVAILABLE_CREDIT` if the order total is greater than available credit
- `decision` is `hold` if `holdReasons` is non-empty, otherwise `approve`.
- `reasonCode` is `holdReasons[0]` on a hold, and `WITHIN_AVAILABLE_CREDIT` on an approve.
- `shortfallCents` is the order total minus available credit when the order exceeds available
  credit, otherwise 0. This is identical to release 1 for every release 1 case.
  On an overdue-only hold it is 0.

### Clerk text

Build `reasonText` from these sentences, joined with single spaces:

| Situation | Sentence |
|---|---|
| Approve | `Approved: order is within available credit of {available}.` (unchanged) |
| Overdue | `Held: {overdue} overdue; oldest unpaid invoice {invoiceId} is {days} days past due.` |
| Exceeds credit, no overdue | `Held: order exceeds available credit of {available} by {shortfall}.` (unchanged) |
| Exceeds credit, after an overdue sentence | `It also exceeds available credit of {available} by {shortfall}.` |
| Any hold with pending > 0, last | `{pending} in pending payments not yet counted.` |

Money is formatted exactly as in release 1. `{days}` is a plain integer (always 31 or more,
so no singular form is needed). For the release 1 cases, the result is exactly the release 1
text.

## Synthetic data (`data/customers.json`)

The existing invoices gain due dates, and one customer is added. Payments are unchanged.

`amountCents` must be ≥ 0 on every invoice and payment; a negative amount is a load error (ruled during the final review, 29 November 2026; credit notes are out of scope).

| Invoice | Customer | Amount | Status | dueDate |
|---|---|---|---|---|
| INV-1001 | C001 | 320000 | open | 2026-11-20 |
| INV-1002 | C001 | 80000 | open | 2026-11-10 |
| INV-1003 | C001 | 100000 | cancelled | 2026-11-05 |
| INV-4001 | C004 | 50000 | open | 2026-11-15 |
| INV-5001 | C005 | 100000 | open | 2026-11-25 |
| INV-6001 | C006 | 70000 | open | 2026-11-12 |
| INV-6002 | C006 | 50000 | open | 2026-11-28 |

New customer, appended after C006:

| Id | Name | Limit | Invoices | Payments | Owed | Pending | Available |
|---|---|---|---|---|---|---|---|
| C007 | Westfield Provisions | 100000 | INV-7001 50000 open due 2026-10-01; INV-7002 30000 open due 2026-11-15 | PAY-7001 49999 cleared | 30001 | 0 | 69999 |

**Allocation reference** (oldest first):
- **C001:** cleared 150000 fully pays INV-1002 (due 11-10, 80000). The remaining 70000 goes to
  INV-1001, leaving **250000 unpaid on INV-1001** (due 11-20).
- **C004:** INV-4001 is fully paid.
- **C005:** no cleared payments, so INV-5001 is 100000 unpaid.
- **C006:** no payments, so INV-6001 is 70000 unpaid and INV-6002 is 50000 unpaid.
- **C007:** 49999 goes to INV-7001, leaving **1 cent unpaid**. INV-7002 is 30000 unpaid.

`GET /api/customers` now returns seven customers. Its item shape is unchanged.

## API contract changes (C# and Rust, identical)

`POST /api/credit-checks` request (CC-25): `{"customerId":"C001","orderTotal":"3000.00","asOfDate":"2026-12-21"}`.
`asOfDate` is optional:
- If it is present but not a string, the response is 400 `INVALID_REQUEST`.
- If it is a string that fails the date grammar, the response is 400 `INVALID_AS_OF_DATE`.

**Validation order:** request shape, then order total, then as-of date, then customer.

The success body gains four fields, for 15 in total:

```json
{
  "customerId": "C001",
  "customerName": "Harbour Foods",
  "creditLimitCents": 500000,
  "balanceOwedCents": 250000,
  "pendingPaymentsCents": 70000,
  "availableCreditCents": 250000,
  "orderTotalCents": 300000,
  "decision": "hold",
  "reasonCode": "OVERDUE_INVOICE",
  "reasonText": "Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. It also exceeds available credit of $2,500.00 by $500.00. $700.00 in pending payments not yet counted.",
  "shortfallCents": 50000,
  "holdReasons": ["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"],
  "overdueCents": 250000,
  "oldestOverdueInvoiceId": "INV-1001",
  "oldestOverdueDays": 31
}
```

On approve, `holdReasons` is `[]` and the two `oldest…` fields are `null`.

The Delphi command line becomes
`CreditCheckCli.exe --data <path> [--as-of <YYYY-MM-DD>] <customerId> <orderTotal>`, with
exit code 2 for `INVALID_AS_OF_DATE`. `--as-of ""` is an invalid date, not an omitted one.

## Screens

- **Delphi form:** an **As of** date field next to the order total, defaulting to today. A
  date picker is fine. The result area shows the decision and the full `reasonText`. When
  there are two reasons, the decision label still reads `HOLD`.
- **Browser page:** an **As of** date input, defaulting to today and sent as `asOfDate`. The
  result shows `reasonText` verbatim. A 400 `INVALID_AS_OF_DATE` shows
  `Enter a valid date (YYYY-MM-DD).`

## Shared cases (`spec/credit-check-cases.json`)

### Dated amendment to release 1 cases (29 November 2026)

**How the amendment is recorded** (builder's call, settled during review):
- `spec/credit-check-cases.json` gains a top-level `"amendments"` array. Its first entry is
  `{"date": "2026-11-29", "release": 2, "summary": "CC-01..CC-21 gain asOfDate 2026-12-01 and the four release 2 fields; decisions, amounts and reasonText unchanged. CC-22..CC-38 added."}`.
  The checker ignores this key.
- The release 1 design gets a short dated "Amendments" section that points here.
  Nothing else in it is edited.

Every case CC-01 to CC-21 gains `"asOfDate": "2026-12-01"`. Every 200 body gains these four
fields:
- `"holdReasons"`: `[]` on approve, `["EXCEEDS_AVAILABLE_CREDIT"]` on hold
- `"overdueCents": 0`
- `"oldestOverdueInvoiceId": null`
- `"oldestOverdueDays": null`

Every other value stays exactly as release 1 froze it. On 2026-12-01 no release 1 invoice is
more than 30 days past due:

| Invoice | Days past due on 2026-12-01 |
|---|---|
| INV-1001 | 11 |
| INV-1002 | 21 |
| INV-5001 | 6 |
| INV-6001 | 19 |
| INV-6002 | 3 |

INV-4001 is fully paid.

### New cases

Each successful case also checks `customerId`, `customerName`, `creditLimitCents`,
`balanceOwedCents` and `pendingPaymentsCents` against the data tables. For the customers
used here, C001 is 500000 / 250000 / 70000, C002 is 300000 / 0 / 0, C006 is
100000 / 120000 / 0, and C007 is 100000 / 30001 / 0.

| Case | Customer | orderTotal | asOfDate | Decision | holdReasons | Available | Shortfall | overdueCents | Oldest (id, days) |
|---|---|---|---|---|---|---|---|---|---|
| CC-22 oldest invoice paid first | C001 | `1000.00` | `2026-12-11` | approve | [] | 250000 | 0 | 0 | null, null |
| CC-23 30 days past due | C001 | `1000.00` | `2026-12-20` | approve | [] | 250000 | 0 | 0 | null, null |
| CC-24 31 days past due | C001 | `1000.00` | `2026-12-21` | hold | [OVERDUE_INVOICE] | 250000 | 0 | 250000 | INV-1001, 31 |
| CC-25 both reasons | C001 | `3000.00` | `2026-12-21` | hold | [OVERDUE_INVOICE, EXCEEDS_AVAILABLE_CREDIT] | 250000 | 50000 | 250000 | INV-1001, 31 |
| CC-26 two overdue, over limit | C006 | `0.01` | `2027-01-15` | hold | [OVERDUE_INVOICE, EXCEEDS_AVAILABLE_CREDIT] | -20000 | 20001 | 120000 | INV-6001, 64 |
| CC-27 one-cent remainder | C007 | `100.00` | `2026-12-01` | hold | [OVERDUE_INVOICE] | 69999 | 0 | 1 | INV-7001, 61 |
| CC-28 no asOfDate | C002 | `100.00` | (omitted) | approve | [] | 300000 | 0 | 0 | null, null |
| CC-29 leap day | C002 | `100.00` | `2028-02-29` | approve | [] | 300000 | 0 | 0 | null, null |
| CC-37 leading zeros | C001 | `007.50` | `2026-12-01` | approve | [] | 250000 | 0 | 0 | null, null |
| CC-38 two thousands separators | C002 | `999999999.99` | `2026-12-01` | hold | [EXCEEDS_AVAILABLE_CREDIT] | 300000 | 99999699999 | 0 | null, null |

`orderTotalCents`: CC-22, CC-23, CC-24 and CC-26 are 100000, 100000, 100000 and 1 in that
order. The rest are CC-25 300000, CC-27 10000, CC-28 10000, CC-29 10000, CC-37 750,
CC-38 99999999999.

`reasonCode` is `WITHIN_AVAILABLE_CREDIT` on approve and the first `holdReasons` entry on
hold.

`reasonText`:

| Case | reasonText |
|---|---|
| CC-22, CC-23, CC-37 | Approved: order is within available credit of $2,500.00. |
| CC-24 | Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. $700.00 in pending payments not yet counted. |
| CC-25 | Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. It also exceeds available credit of $2,500.00 by $500.00. $700.00 in pending payments not yet counted. |
| CC-26 | Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $200.01. |
| CC-27 | Held: $0.01 overdue; oldest unpaid invoice INV-7001 is 61 days past due. |
| CC-28, CC-29 | Approved: order is within available credit of $3,000.00. |
| CC-38 | Held: order exceeds available credit of $3,000.00 by $999,996,999.99. |

New error cases:

| Case | Customer | orderTotal | asOfDate | Status | error.code |
|---|---|---|---|---|---|
| CC-30 not a leap year | C002 | `100.00` | `2027-02-29` | 400 | INVALID_AS_OF_DATE |
| CC-31 not zero-padded | C002 | `100.00` | `2026-12-1` | 400 | INVALID_AS_OF_DATE |
| CC-32 empty date | C002 | `100.00` | `""` | 400 | INVALID_AS_OF_DATE |
| CC-33 total checked before date | C001 | `abc` | `2026-02-30` | 400 | INVALID_ORDER_TOTAL |
| CC-34 date checked before customer | C999 | `10.00` | `2026-02-30` | 400 | INVALID_AS_OF_DATE |
| CC-35 leading space | C001 | ` 10.00` | `2026-12-01` | 400 | INVALID_ORDER_TOTAL |
| CC-36 trailing space | C001 | `10.00 ` | `2026-12-01` | 400 | INVALID_ORDER_TOTAL |

That makes 38 cases in total: 23 successful and 15 errors.

What the cases pin:
- CC-22 is the oldest-first allocation: INV-1002 is 31 days past due but fully paid.
- CC-23 and CC-24 are the 30/31-day boundary.
- CC-24 also shows a pending payment does not save an overdue invoice.
- CC-25 and CC-26 report both reasons. CC-26 sums two overdue invoices and picks the oldest.
- CC-27 shows a one-cent remainder counts.
- CC-28 shows the date is optional.
- CC-29 to CC-32 cover date validation.
- CC-33 and CC-34 cover validation order.
- CC-35 to CC-38 are the input cases held back from release 1.

## Failure demonstrations

### Demo 1 (existing, C#): pending payment counted as cleared, amended

The C# implementation computes the cleared total in one place. The demo still replaces that
one filter line, and the bug now also changes allocation. Under the bug, C001 has cleared
220000, owed 180000 and available 320000. Allocation fully pays INV-1002 and leaves 180000
unpaid on INV-1001. C005 has available 25000.

`spec/demo-pending-bug-expected.json` becomes exactly these 13 cases:

| Case | Fields that differ under the bug |
|---|---|
| CC-01, CC-02, CC-05, CC-06 | balanceOwedCents, availableCreditCents, reasonText (unchanged from release 1) |
| CC-03, CC-04, CC-07, CC-12 | balanceOwedCents, availableCreditCents, decision, reasonCode, reasonText, shortfallCents, **holdReasons** |
| CC-22, CC-23, CC-37 | balanceOwedCents, availableCreditCents, reasonText |
| CC-24 | balanceOwedCents, availableCreditCents, overdueCents, reasonText |
| CC-25 | balanceOwedCents, availableCreditCents, overdueCents, holdReasons, reasonText, shortfallCents |

For CC-25 under the bug, the order fits the inflated credit, so only the overdue reason
remains. `reasonCode` stays `OVERDUE_INVOICE`.

### Demo 2 (new, Rust): payments allocated newest first

`scripts/demo-newest-first-bug.ps1` copies `rust/` to a scratch folder. It reverses the
allocation sort, changing the one line that orders open invoices by `(dueDate, id)` ascending
so it orders them descending, and stops unless that line occurs exactly once. It runs the
modified API on port 5198 and passes only if the failures equal
`spec/demo-newest-first-expected.json` exactly. The script stops the API and deletes the copy
in a `finally`.

Under the bug, C001's 150000 goes to INV-1001 first, leaving INV-1001 170000 unpaid and
INV-1002 80000 unpaid. C007's 49999 fully pays INV-7002 and leaves INV-7001 30001 unpaid.
Exactly these 5 cases fail:

| Case | Fields that differ under the bug |
|---|---|
| CC-22, CC-23 | decision, reasonCode, reasonText, holdReasons, overdueCents, oldestOverdueInvoiceId, oldestOverdueDays (INV-1002 becomes overdue at 31 and 40 days) |
| CC-24, CC-25 | oldestOverdueInvoiceId, oldestOverdueDays, reasonText (overdue total is still 250000, but the oldest becomes INV-1002 at 41 days) |
| CC-27 | overdueCents (30001), reasonText |

## Checks and scripts

- `check.ps1` sends `asOfDate` when the case has one. For the CLI, it passes
  `--as-of <value>`, including an empty value for CC-32, and omits it for CC-28. Comparison
  stays exact: case-sensitive values, unexpected fields fail. `null` and `[]` compare as JSON
  values.
- Known pitfall: in `check.ps1`, `Get-Prop` currently returns `$p.Value`, which PowerShell
  unrolls. That turns an expected `[]` into `$null` and a one-element list into a bare
  string. Return arrays intact (for example `return ,$p.Value`), compare them element by
  element in order, and add a self-test mutation that changes `holdReasons`.
- `check-all.ps1` runs both demos at the end.
- CI is unchanged apart from the new case count.

## Build order and done

1. Amend the data and cases files: the release 1 amendment, the new cases and both demo
   expectation files. Update the checker (`asOfDate`, `--as-of`) and its self-test.
2. Delphi: date parsing, an overdue rules unit, the credit check composing both, the CLI
   `--as-of` option, the form's As of field, and tests.
3. C#: the same, plus the API `asOfDate` field and tests. Demo 1 must still pass with its
   amended expectation.
4. Rust: the same, plus demo 2.
5. Browser page: the As of field and the date error text.
6. README: release 2 scope, dated measured results, both demos.

Release 2 is done when `check-all.ps1` reports 38 out of 38 for each of Delphi, C# and Rust
on this machine, both demos pass with exactly their expected failure sets, and CI is green
for C# and Rust on 38 out of 38.

## Left to the builder

- Internal structure within the "separate overdue unit composed by the credit check"
  approach.
- The date-parsing implementation in each language. No locale-dependent parsing. Leap-year
  rules must be Gregorian.
- Visual placement of the As of field within the existing layouts.

## Amendments

- 30 November 2026 (release 3): CC-01 to CC-38 gain `"lines": null` in every 200 body, with
  decisions, amounts and `reasonText` unchanged. See
  `docs/superpowers/specs/2026-11-30-quantity-pricing-design.md`.
