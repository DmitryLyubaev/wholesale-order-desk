# Release 11: dispatch an order (design)

Date: 5 December 2026. Status: direction proposed by Claude; Dmitry chose dispatching over
receiving stock, and chose that a dispatched order becomes an invoice.
Builds on: the release 1–10 designs in this folder, last
`docs/superpowers/specs/2026-12-05-saved-orders-list-design.md` (release 10). Everything they
specify still holds unless this document amends it.

## Intent

Since release 8 a saved order counts until it is cancelled, and cancelling is the only way an
order stops counting. A real order does not end that way: it ships, and the customer is
invoiced. Release 11 lets the clerk dispatch a saved open order. The goods leave the warehouse
for good, and the order's total stops being "on open orders" and becomes an unpaid invoice,
due 30 days after dispatch. From then on the release 1 and 2 rules treat it like any other
invoice: it is part of the balance owed, cleared payments pay it oldest first, and once it is
more than 30 days past due it holds the customer.

So the order's life is complete: saved, amended, cancelled or dispatched. The release ties the
order features (releases 7 to 10) back to the first two credit rules, shows the "add one
feature, port it twice, prove parity" pattern an eleventh time, and adds an eleventh failure
demonstration, this time against Rust.

## Goals

- Dispatch a saved open order, on a date (the as-of date of the dispatch). It is stored, keeps
  its number and lines, reads back with its dispatch date, and can no longer be amended,
  previewed, cancelled or dispatched again.
- Only a whole order is dispatched, and only when the stock still in the warehouse covers it.
- A dispatched order counts in every check of its customer as an open invoice of its saved
  total, due 30 days after its dispatch date, through the unchanged release 1 and 2 rules.
- A dispatched order's quantities leave the stock for good, for every customer's checks.
- New shared order scenarios, written down before the code, run against Delphi, C# and Rust.
- An eleventh failure demonstration ("a dispatched order still counts as open"), against Rust.

## Non-goals

- Dispatching part of an order, splitting an order, or dispatching a back order later.
- Receiving stock, recording payments, or editing invoices in `data/customers.json`. Neither
  data file is ever written.
- Payment terms per customer, a delivery address, a carrier, a dispatch reference or an
  invoice number other than the one below.
- Un-dispatching, or cancelling a dispatched order.
- Re-running the credit check at dispatch. The order was approved when it was saved or last
  amended.
- Showing stock net of dispatches in the product list. `GET /api/products` and both screens'
  product lists keep the catalogue figure, as release 8 decided for open orders; the stock hold
  text gives the figure that counts.
- New fields in the credit-check body (it stays at 20 fields), and any change to the 102 shared
  cases.

## Anti-goals

- Any change to any answer when the database holds no dispatched orders, apart from the new
  `dispatchDate` field (always `null`) on reads and lists. The 102 cases keep passing unchanged.
- A dispatched order counted twice: as an open order and as an invoice, or its stock taken off
  twice. (Demo 11 is exactly this bug.)
- A dispatched order that frees credit or stock on the day it ships. Dispatch moves the total
  from "on open orders" to the balance owed, and the quantities from "on open orders" to gone;
  available credit and available stock are the same just before and just after.
- A dispatch that ships more than the warehouse holds.
- An order number used twice, or a dispatched order that can be changed.
- The same anti-goals as before: no drifting ports, no workplace material, Gmail identity only,
  repository private until Dmitry approves publication.

## Approaches considered

**What a dispatched order counts as** (Dmitry's choice):

1. **An open invoice of its saved total, due 30 days after dispatch (picked).** It joins the
   customer's invoices for balance owed, oldest-first allocation of cleared payments and the
   overdue hold. Available credit does not move at dispatch; later the order can make the
   customer overdue.
2. An open order for credit, forever, with only its stock gone. Rejected: nothing would ever
   stop it counting, and it could never fall overdue, which is not how a wholesaler works.

**How much is dispatched** (Claude's call):

1. **The whole order, refused unless the warehouse covers it (picked).** Simple to state and the
   same in all three stacks. An order with a back order cannot be dispatched in this release,
   since no stock ever comes in; the clerk cancels it and saves what is in stock (OS-36).
2. What is in stock, leaving the rest open as a back order. Closer to release 5's "the back
   order is not invoiced until it ships", but it splits one order into two records with one
   number, and every read, list and amendment rule would need to say which part it means.
   Left for a later release, with receiving stock.

**How a dispatch is stored** (Claude's call, following release 8's cancellations):

1. **A separate `dispatched_orders` table holding the order number and dispatch date
   (picked).** `CREATE TABLE IF NOT EXISTS` adds it to a release 7 to 10 file when it is opened,
   so no migration code is needed, and it is within SQLite 3.9.
2. A status column on `orders`. Rejected for the same reason as in release 8: older files lack
   it.

**Builder's calls, recorded here:**

- Payment terms are 30 days for every customer (dispatch date + 30 calendar days). The overdue
  rule is unchanged, so a dispatched order holds its customer from 31 days after its due date,
  61 days after dispatch.
- A dispatched order's invoice id is `ORD-{n}` (`ORD-1`, `ORD-12`, no padding). Release 2's
  tie-break sorts ids ordinally, so two invoices with the same due date order `ORD-12` before
  `ORD-2`; that only changes which id the overdue text names, never an amount.
- Whether the warehouse covers a dispatch looks only at stock on hand: the catalogue figure
  minus what has already been dispatched. Other open orders do not block a dispatch, because
  open orders have no priority among themselves (release 8). Requiring room for them as well
  would refuse an order saved first in full whenever a later order holds a back order (OS-37).
- A dispatch dated before the order's date is refused. An order with no date (saved before
  release 10) can be dispatched on any date.
- Delphi exit 4 now means any 409 answer, not only `ORDER_CANCELLED`; the body names the code.
  The checker already maps exit 4 to `409` and compares the code from the body.
- The eleventh demonstration runs against Rust, continuing the rotation (C#, Rust, Delphi, ...,
  Delphi for 9, C# for 10, Rust for 11), on port 5192.

## Rules

### Database

Each application adds one table, created when the file is opened:

```sql
CREATE TABLE IF NOT EXISTS dispatched_orders (
  order_id INTEGER PRIMARY KEY REFERENCES orders(order_id),
  dispatch_date TEXT NOT NULL
);
```

- `dispatch_date` is `YYYY-MM-DD`.
- An order is **cancelled** if its number is in `cancelled_orders`, **dispatched** if it is in
  `dispatched_orders`, and **open** otherwise. No order is ever in both tables.
- Numbering is unchanged: one more than the highest `order_id` in `orders`.
- Reset deletes every row from all four tables.
- Dispatch runs in one `BEGIN IMMEDIATE` transaction (release 7's settings per stack). The
  order's state and the dispatched quantities are read inside it, so two dispatches that each
  fit cannot together ship more than the warehouse holds.

### What dispatched orders do to a check

For a check of customer `C` (leaving out order `n` when amending or previewing order `n`, as
before; a dispatched order is never `n`, because amending it is refused first):

- **Invoices.** Each of `C`'s dispatched orders is added to `C`'s invoices from
  `data/customers.json` as `{ "id": "ORD-{n}", "amountCents": order_total_cents, "status":
  "open", "dueDate": dispatch_date + 30 days }`, before the release 1 and 2 rules run. Those
  rules (balance owed, allocation oldest first by due date then id, overdue at more than 30
  days, the oldest overdue invoice, every text) run on the combined list unchanged. An invoice
  counts in the balance owed whatever the check's as-of date, as the data file's invoices
  already do.
- **Open orders.** `openOrdersCents` and `openQuantity(p)` (release 8) count open orders only:
  neither cancelled nor dispatched.
- **Stock.** `dispatchedQuantity(p)` = the sum of `quantity` over the `order_lines` of every
  customer's dispatched orders, for product `p`. Stock available for product `p` =
  max(0, catalogue `availableQuantity` − `dispatchedQuantity(p)` − `openQuantity(p)`), taken off
  before release 4's allocation exactly as release 8 does. The shortage text's `{a}` is that
  figure; its "{z} on open orders" note is unchanged and has no dispatched counterpart.
- A plain credit check counts dispatched orders from the API's own database; the Delphi command
  line counts them only with `--db`, as for open orders.

With no dispatched orders, every figure and text is exactly as in release 10.

### Read and list (amended)

The read body, and every element of the list body, gains `"dispatchDate"` after `"cancelled"`:
the dispatch date as `YYYY-MM-DD`, or `null` when the order is not dispatched.

```json
{ "orderId": 1, "customerId": "C002", "orderTotalCents": 21000, "cancelled": false,
  "dispatchDate": "2026-12-01", "lines": [ { "productId": "P001", "quantity": 20 } ] }
```

The list's order is unchanged (`order_date IS NULL, order_date DESC, order_id DESC`).

### Dispatch (new)

`POST /api/orders/{orderId}/dispatch` with body `{}` or `{ "asOfDate": "YYYY-MM-DD" }` and
`Content-Type: application/json`. The dispatch date is `asOfDate`, or, when it is left out,
the same default date a save uses for its as-of date.

Validation order:

1. Content type: anything else is `415 UNSUPPORTED_MEDIA_TYPE`.
2. Shape: a body that is not a JSON object, or that has any field other than `asOfDate`, or an
   `asOfDate` that is not a string, is `400 INVALID_REQUEST`.
3. Date: an `asOfDate` that fails release 2's date grammar is `400 INVALID_AS_OF_DATE`.
4. The order: the release 7 path rule applies, and a number that is not valid or not stored is
   `404 ORDER_NOT_FOUND`.
5. State: a cancelled order is `409 ORDER_CANCELLED`; a dispatched one is
   `409 ORDER_DISPATCHED`.
6. Date order: a dispatch date earlier than the order's `order_date` is
   `409 DISPATCH_BEFORE_ORDER_DATE`. The same date is allowed.
7. Stock: if, for any product on the order, the order's quantity of it (summed over its lines)
   is more than catalogue `availableQuantity` − `dispatchedQuantity(p)`, the answer is
   `409 NOT_ENOUGH_STOCK` and nothing changes.

On success the order number and dispatch date go into `dispatched_orders`, and the answer is
`200` with the read body, `dispatchDate` set.

### Amend, preview and cancel (amended)

Wherever release 8 answers `409 ORDER_CANCELLED` for a cancelled order (amend, preview,
cancel), a dispatched order is answered `409 ORDER_DISPATCHED` at the same point, and nothing
changes.

### Save (amended)

Unchanged apart from counting dispatched orders as above.

## API contract changes (C# and Rust, identical)

- New: `POST /api/orders/{orderId}/dispatch`. The content type rule (415) applies to it.
- New error codes, all 409: `ORDER_DISPATCHED`, `DISPATCH_BEFORE_ORDER_DATE`,
  `NOT_ENOUGH_STOCK`. Messages are fixed by the plan.
- `GET /api/orders/{orderId}` and `GET /api/customers/{id}/orders` gain `dispatchDate`; so do
  the save, amend, cancel and dispatch answers that carry a read body.
- `POST /api/credit-checks`, saves, amendments and previews: same bodies, now counting
  dispatched orders.
- `GET /api/customers`: same fields, but each customer's `balanceOwedCents` now includes that
  customer's dispatched orders, through the same balance-owed code the checks use, read from
  the database on each request (a read transaction, taking no write lock, as the list does).
  With no dispatched orders every figure is as before. `pendingPaymentsCents` is unchanged.
  (Dmitry's choice, from the builder check: release 11's point is that a dispatched order is
  owed, so the screens' "Owed" figure must not go stale.)
- `GET /api/products`: unchanged.

### Delphi command line

- `--db <p> [--as-of <d>] --dispatch <orderId>`: output is the read body. Exit 3 is
  `ORDER_NOT_FOUND`, exit 4 any 409, exit 2 a 400.
- `--dispatch` without `--db`, or combined with `--line`, `--save`, `--amend`, `--cancel`,
  `--order`, `--orders` or `--allow-partial`, is a bad argument (exit 1).
- `--order` and `--orders` output gains `dispatchDate`.

## Screens

- **Dispatch order** button, enabled while a saved open order is loaded. Like Cancel order
  (release 8), it first asks `Dispatch order {n}? It cannot be undone.` (Yes / No on the form,
  OK / Cancel on the page) and sends nothing on No. It dispatches the stored order on the
  screen's as-of date, whatever lines the clerk has edited since loading it. On success the
  screen's lines are refilled from the answer's read body, so they show exactly what shipped,
  and it shows `Order {n} dispatched.` The amendment ends; the customer stays on the screen.
  (Claude's call, from the builder check: the prompt follows Cancel order's precedent; the
  refill keeps the screen from showing goods that were not shipped.)
- A dispatch answered with an error shows the API's message (Delphi: the same message from its
  own units) and leaves the order loaded, except `ORDER_CANCELLED` and `ORDER_DISPATCHED`,
  which show `Order {n} is cancelled.` or `Order {n} is dispatched.` and end the amendment.
  Amendment (5 December 2026, from the final review): `ORDER_NOT_FOUND` is a third exception,
  showing `No order {n}.` and ending the amendment, as both screens' Cancel and Save amendment
  already do.
- **Loading a dispatched order** fills in its customer and lines but does not start an
  amendment, and shows `Order {n} is dispatched.` Save order then saves those lines as a new
  order.
- An amend, preview or cancel answered `ORDER_DISPATCHED` shows `Order {n} is dispatched.` and
  ends the amendment.
- **Owed:** the customer summary's "Owed" figure includes the customer's dispatched orders. The
  browser page takes it from `GET /api/customers` and fetches that again after a dispatch and
  after a reset; the Delphi form works it out from the data file plus its own database through
  the same units as the checks, and recomputes it after a dispatch. With no dispatched orders
  it is exactly as before.
- **Saved orders list:** the state part of an item is `open`, `cancelled` or `dispatched`; the
  rest of the item text is unchanged. The list refreshes after a dispatch.
- Neither screen computes anything about dispatches; the browser page shows what the API
  returns, and the Delphi form uses its own database through the same units as the command
  line.

## Shared order scenarios (`spec/order-scenarios.json`)

### Amendment to OS-01 to OS-30 (dated 5 December 2026, recorded in the file)

Every read body and every list element gains `"dispatchDate": null`. Nothing else changes.

### New step kind

`dispatch` (with `orderId`, optional `asOfDate`): status 200, 400, 404 or 409. On Delphi,
`--dispatch` with the scenario's `--db` and `--as-of`.

### New scenarios

All use C002 as of 2026-12-01 (saves, checks and dispatches) unless noted. P001 is $12.00,
$10.50 from 10 and $9.00 from 50, 60 in the catalogue; P003 is $19.99, 9999.

| Scenario | Steps → expected |
|---|---|
| OS-31 dispatch moves an order from open orders to the balance owed | save P001 "20" → 201 order 1 (21000); dispatch 1 → 200, `dispatchDate` "2026-12-01", cancelled false, [P001 20], 21000; check typed "2800.00" → 200 hold, available 279000, shortfall 1000, `Held: order exceeds available credit of $2,790.00 by $10.00.` (no open-orders note) |
| OS-32 dispatched stock has left the warehouse | save P001 "40" → 201 order 1 (42000); dispatch 1 → 200; save P001 "21" → 200 saved false, hold, allocated 20 short 1, `Held: not enough stock of P001 (21 ordered, 20 available).`; save P001 "20" → 201 order 2, `Approved: order is within available credit of $2,580.00.` |
| OS-33 a dispatched order falls overdue 61 days after dispatch | save P001 "20" → 201 order 1; dispatch 1 → 200 (due 2026-12-31); check typed "100.00" as of 2027-01-30 → 200 approve, available 279000, `Approved: order is within available credit of $2,790.00.`; check typed "100.00" as of 2027-01-31 → 200 hold `OVERDUE_INVOICE`, overdue 21000, oldest `ORD-1`, 31 days, `Held: $210.00 overdue; oldest unpaid invoice ORD-1 is 31 days past due.` |
| OS-34 cleared payments pay a dispatched order, oldest first (C004) | save C004 P001 "40" → 201 order 1 (42000), `Approved: order is within available credit of $2,300.00.`; dispatch 1 → 200; check C004 typed "100.00" as of 2027-01-31 → 200 hold `OVERDUE_INVOICE`, available 188000, overdue 12000, oldest `ORD-1`, 31 days, `Held: $120.00 overdue; oldest unpaid invoice ORD-1 is 31 days past due.` (INV-4001 absorbs $500.00 of the $800.00 cleared, ORD-1 the other $300.00) |
| OS-35 a dispatched order is final | save P001 "20" → 201 order 1; dispatch 1 → 200; dispatch 1 → 409 ORDER_DISPATCHED; amend 1 with P001 "25" → 409 ORDER_DISPATCHED; preview 1 with P001 "25" → 409 ORDER_DISPATCHED; cancel 1 → 409 ORDER_DISPATCHED; read 1 → 200, `dispatchDate` "2026-12-01" |
| OS-36 only a whole order in stock is dispatched | save P001 "61", allowPartial → 201 order 1 (54900); dispatch 1 → 409 NOT_ENOUGH_STOCK; read 1 → `dispatchDate` null; cancel 1 → 200; save P001 "60" → 201 order 2 (54000), `Approved: order is within available credit of $3,000.00.`; dispatch 2 → 200 |
| OS-37 open orders do not block a dispatch | save P001 "20" → 201 order 1 (21000); save P001 "41", allowPartial → 201 order 2 (43050; 40 ship, 1 on back order); dispatch 1 → 200; dispatch 2 → 409 NOT_ENOUGH_STOCK (40 on hand) |
| OS-38 the list shows dispatched orders | save P001 "20" → 201 order 1; save P003 "5" → 201 order 2; dispatch 1 → 200; cancel 2 → 200; list C002 → [order 2: cancelled true, `dispatchDate` null; order 1: cancelled false, `dispatchDate` "2026-12-01"] |
| OS-39 dispatch errors | dispatch 7 → 404 ORDER_NOT_FOUND; save P001 "20" → 201 order 1; dispatch 1 as of "2026-02-30" → 400 INVALID_AS_OF_DATE; dispatch 1 as of "2026-11-30" → 409 DISPATCH_BEFORE_ORDER_DATE; save P003 "5" → 201 order 2; cancel 2 → 200; dispatch 2 → 409 ORDER_CANCELLED; read 1 → `dispatchDate` null |

The builder check recomputed every figure in this table, and in the demo 2 and demo 11
descriptions below, against the earlier rules and data, and found them right. Exact bodies
(every field) are written in the file by the plan's first task and checked by a
throwaway script against these rules; amounts follow the release 3–10 rules and catalogue.
`INVALID_REQUEST` for a dispatch body is pinned by the API tests, not by a scenario (the
Delphi command line has no body to get wrong). So is `GET /api/customers`' owed figure after a
dispatch (C# and Rust API tests; a Delphi unit test for the form's figure), since the checker has
no customers step.

The new scenarios use only C002 and C004. No quantity sits on a price break other than the
first, no product is split across lines, no amendment or preview reaches the check (OS-35's are
answered 409 first), and every partial save (OS-36.1, OS-37.2) ships within credit either way.
So demos 1 and 3 to 6, 8, 9 and 10 should keep their expected sets. Two demos change, and their
expectation files get dated amendments written by the plan's first task:

- **Demo 2 (Rust, payments allocated newest first).** In OS-34.3 the cleared $800.00 goes to
  ORD-1 first, so INV-4001 is left $120.00 unpaid and is named instead: `oldest unpaid invoice
  INV-4001 is 77 days past due`. The bug now shows on a dispatched order too.
- **Demo 7 (C#, a held order is saved anyway).** OS-32.3's held save is stored under the bug and
  then counts, so OS-32.4 changes as well.

The plan's first task confirms, with the throwaway script, which demos change and writes their
exact sets.

## Failure demonstrations

### Demos 1 to 10 (existing)

Unchanged scripts. Demos 2 and 7 get re-derived expectation files (above); the rest keep
exactly their expected failure sets.

### Demo 11 (new, Rust): a dispatched order still counts as open

`scripts/demo-dispatched-still-open-bug.ps1` (port 5192) copies the Rust sources to a scratch
folder. It removes the leaving-out of dispatched orders from the open-order figures (a pinned
line, exact text fixed by the plan and occurring exactly once in the Rust sources), and stops
unless the original occurs exactly once. It builds and starts the API from the copy with a
fresh database and `--allow-reset`, runs the checker against it, and passes only if the
failures equal `spec/demo-dispatched-still-open-expected.json` exactly. It deletes the copy and
stops the API in a `finally`. Rust's open-order credit total and open quantities are two
separate SQL statements today, so both must take their "not dispatched" condition from one
shared piece of text for the single pinned line to double-count both credit and stock.

Under the bug a dispatched order counts twice, as an invoice and as an open order. The headline
is OS-31.3: `Held: order exceeds available credit of $2,580.00 ($210.00 on open orders) by
$220.00.` instead of `$2,790.00 ... by $10.00`. OS-32's stock is taken off twice (`21 ordered,
0 available, 40 on open orders`), and OS-33 and OS-34 show reduced available credit. The plan's
first task writes the exact set.

## Checks and scripts

- `check.ps1` runs the `dispatch` step and reports, for example,
  `csharp: 102/102 cases, 39/39 scenarios`.
- The self-test and fake command line move in the same commit as the scenarios.
- `check-all.ps1` runs demo 11 after demo 10, adds port 5192 to its "port must be free"
  checks, and asserts exit 1 for `--dispatch` without `--db` and for `--dispatch` with `--line`.
- CI is unchanged apart from what `check.ps1` now does.
- The README gains a release 11 section, updated "Later releases" (partial dispatch, receiving
  stock), measured results and two screenshots with accurate captions.

## Build order and done

1. Scenarios and checker: the dated amendment to OS-01 to OS-30, OS-31 to OS-39, the `dispatch`
   step, demo 2's and demo 7's re-derived expectation files, demo 11's expectation file, the
   self-test and fake command line.
2. Delphi: `dispatched_orders`, dispatched invoices and quantities in every check, the dispatch
   rules, `--dispatch`, `dispatchDate` on reads and lists, tests. Demos 3, 6 and 9 pass
   unchanged.
3. Delphi form: Dispatch order (with its prompt and the refill), loading a dispatched order, the
   list's state word, Owed including dispatched orders.
4. C#: the same, plus the endpoint and its errors, `GET /api/customers` reading dispatched
   orders, tests. Demos 1, 4, 7 (re-derived) and 10
   pass.
5. Rust: the same, with the shared "not dispatched" condition. Demos 2 (re-derived) and 5 pass.
6. Demo 11 (Rust).
7. Browser page: the same screen changes, refetching customers after a dispatch.
8. `check-all.ps1`, CI, README.

Release 11 is done when `check-all.ps1` reports 102/102 cases and 39/39 scenarios for each of
Delphi, C# and Rust on this machine, all eleven demos pass with exactly their expected failure
sets, and CI is green for C# and Rust on the same.

## Left to the builder

- Internal structure: where the dispatched-order queries live in each stack and how the checks
  receive the extra invoices and quantities, as long as the release 1–10 rules are reused
  unchanged and each demo hook line still occurs once (demo 2's sort line in particular must
  also sort the dispatched invoices).
- The exact pinned Rust line for demo 11, the error messages, and the text of new command-line
  messages (fixed in the plan, then never changed).
- Button placement and styling, keeping the screen texts above.
