# Release 8: open orders count, and orders can be cancelled (design)

Date: 4 December 2026. Status: direction proposed by Claude (the README's "Later releases"
names it). Dmitry chose to add cancelling and chose a separate table for cancellations.
Builds on: the release 1–7 designs in this folder, last
`docs/superpowers/specs/2026-12-04-saved-orders-design.md` (release 7). Everything they
specify still holds unless this document amends it.

## Intent

Release 7 let the clerk save an approved order, but a saved order was only a record. C002,
with $3,000.00 of credit, could save $3,000.00 of orders ten times over, and two orders could
each take all 60 cartons of P001. Release 8 makes saved orders count. A customer's open orders
use up that customer's available credit, and everyone's open orders hold back the stock they
ordered. Every check sees this: a plain credit check, a save and an amendment.

Once orders count, they would pile up forever, so the clerk can also cancel a saved order. A
cancelled order keeps its number and its lines, can still be read back, and no longer counts.

This shows the "add one feature, port it twice, prove parity" pattern an eighth time, with
checks that now depend on what is stored, and adds an eighth failure demonstration, this time
against Rust.

## Goals

- Open orders (saved and not cancelled) count in every check:
  - **Credit:** the customer's own open orders reduce that customer's available credit by their
    saved totals.
  - **Stock:** every customer's open orders hold back the quantities they ordered.
- An amendment does not count against itself: the order being amended is left out.
- Cancel a saved order. It keeps its number, reads back as cancelled, stops counting, and
  can no longer be amended or cancelled again.
- New and amended shared order scenarios, with expected results written down before the code,
  run against Delphi, C# and Rust.
- An eighth failure demonstration ("an order counts against its own amendment"), against Rust.

## Non-goals

- Shipping, invoicing or closing an order. Cancelling is the only way an order stops counting.
- Un-cancelling, cancelling part of an order, a reason or date for a cancellation, listing or
  searching orders.
- New fields in the credit-check body. It stays at 20 fields. Open orders show in
  `availableCreditCents` and in the clerk text (see Rules).
- Showing stock net of open orders in the product list. `GET /api/products` and both screens'
  product lists keep the catalogue figure; the stock hold text gives the figure after open
  orders.
- Any change to the 102 shared cases or their expected answers.

## Anti-goals

- Any change to any answer when the database holds no open orders. The 102 cases keep passing
  unchanged, and demos 1 to 6 keep exactly their expected failure sets.
- A held order or held amendment counting. Only stored orders count, and held ones are never
  stored.
- An order counted against its own amendment, or a cancelled order counted at all.
- An order number used twice. Cancelling the newest order does not free its number.
- Two saves that each pass the check and together exceed the credit or stock. The check and
  the write happen inside one write transaction.
- The same anti-goals as before: no drifting ports, no workplace material, Gmail identity
  only, repository private until Dmitry approves publication.

## Approaches considered

**What an open order holds back** (Claude's call):

1. **Its saved total and its ordered quantities (picked).** The saved total already includes
   any back order (OS-04 saves $549.00, of which $9.00 is back-ordered), which will be invoiced
   too. Holding back the ordered quantities means a back-ordered quantity also waits in line
   for stock. Stock available to a check is the catalogue figure minus open-order quantities,
   never below 0. Simple to state, and the same in all three stacks.
2. The shipped part only: what was allocated at save time. Rejected: it needs the allocation
   stored, and an order's claim on stock would then depend on what was saved before it.

**How the clerk sees open orders** (Claude's call):

1. **In the existing figures and texts (picked).** `availableCreditCents` is the credit limit,
   minus the balance owed, minus open orders. Wherever the text says "available credit of X",
   it adds " (Y on open orders)" when Y is above 0. A stock shortage adds ", Z on open orders"
   when Z is above 0. With no open orders every text is exactly as before. The body keeps its
   20 fields and the 102 cases do not change.
2. New body fields (`openOrdersCents`, per-line open-order quantities). Rejected: every one of
   the 102 cases would gain fields that are always 0, since cases run against an empty
   database, and every demo expectation would need re-checking for nothing.

**How a cancellation is stored** (Dmitry's choice):

1. **A separate `cancelled_orders` table holding the order number (picked).** The order and
   its lines stay as they are, and the number is never reused. `CREATE TABLE IF NOT EXISTS`
   adds the table to a release 7 file when it is opened, so those files keep working with no
   migration code. The table is within SQLite 3.9.
2. A status column on `orders`. Rejected: release 7 files lack the column, so each stack would
   need code to add it to an existing file, which is riskiest in FireDAC.
3. Deleting the order. Rejected: cancelling the newest order would let the next save take its
   number again, and the record would be gone.

**Builder's calls, recorded here:**

- No new dependencies.
- The plain credit check (`POST /api/credit-checks`) counts open orders from the API's own
  database. The Delphi command line's plain check counts them only when `--db` is given; with
  no `--db` there are none, so the 102 cases run the same as before.
- Write routes that change stored orders (save, amend, cancel) require
  `Content-Type: application/json` (parameters such as `charset` allowed). Otherwise they answer
  `415 UNSUPPORTED_MEDIA_TYPE` and change nothing. This closes release 7's parked Minor 1 now
  that a body-less cancel would otherwise make cross-site requests from any open web page more
  damaging. `POST /api/credit-checks` stores nothing and is unchanged.
- After a successful Save order, both screens treat the new order as loaded, as if Load order
  had been used. The button becomes Save amendment and Cancel order is available. This closes
  release 7's parked Minor 3: a second click now amends the order instead of saving a
  duplicate, which would now use up credit and stock.
- The eighth demonstration runs against Rust, continuing the rotation (C#, Rust, Delphi, C#,
  Rust, Delphi, C#, Rust), on port 5194.

## Rules

### Database

Each application adds one table to the release 7 schema, created when the file is opened:

```sql
CREATE TABLE IF NOT EXISTS cancelled_orders (
  order_id INTEGER PRIMARY KEY REFERENCES orders(order_id)
);
```

- An **open order** is a row of `orders` whose `order_id` is not in `cancelled_orders`.
- Numbering is unchanged: one more than the highest `order_id` in `orders`, cancelled or not.
- Reset deletes every row from all three tables.
- Save, amend and cancel each run in one `BEGIN IMMEDIATE` transaction (release 7's settings
  per stack). For save and amend, the open-order totals and quantities are read inside that
  transaction, before the check runs, so a second writer waits and then sees the first
  writer's order. A plain credit check reads them without a write transaction.

### What open orders do to a check

For a check of customer `C`, leaving out order `n` when amending order `n`:

- `openOrdersCents` = the sum of `order_total_cents` over `C`'s open orders, other than `n`.
- `openQuantity(p)` = the sum of `quantity` over the `order_lines` of every customer's open
  orders, other than `n`, for product `p`.
- `availableCreditCents` = credit limit − balance owed − `openOrdersCents`. It can be negative,
  as before.
- Stock available for product `p` = max(0, catalogue `availableQuantity` − `openQuantity(p)`).
  Open quantities are taken off before the figures reach release 4's allocation, which then
  runs on them unchanged (in C#, `StockRules.Allocate` receives a catalogue whose
  `availableQuantity` is already net; the same in the other stacks). Subtracting inside the
  allocation would break demo 4's expected set. The shortage text is given the net figure and
  the open quantity.
- Everything else (overdue, pricing, partial shipping, the release 6 amendment rules,
  `AMENDMENT_REDUCES_ORDER`) is unchanged and simply uses those figures. A typed-total check
  counts open orders for credit; it has no lines, so stock does not apply.

Texts. With no open orders they are exactly as before. With open orders:

- Every "available credit of {X}" becomes "available credit of {X} ({Y} on open orders)" when
  `openOrdersCents` Y > 0. For example: `Approved: order is within available credit of
  $2,790.00 ($210.00 on open orders).` and `Held: order exceeds available credit of $2,790.00
  ($210.00 on open orders) by $10.00.`
- Each stock shortage entry "{p} ({o} ordered, {a} available)" becomes "{p} ({o} ordered, {a}
  available, {z} on open orders)" when `openQuantity(p)` z > 0. `{a}` is the figure after open
  orders. For example: `Held: not enough stock of P001 (21 ordered, 20 available, 40 on open
  orders).`

### Read (amended)

The body gains `"cancelled"` (true or false) after `orderTotalCents`:

```json
{ "orderId": 1, "customerId": "C002", "orderTotalCents": 21000, "cancelled": false,
  "lines": [ { "productId": "P001", "quantity": 20 } ] }
```

A cancelled order is still read back with `200`.

### Cancel (new)

`POST /api/orders/{orderId}/cancellation` with body `{}` and `Content-Type: application/json`.

Validation order:

1. Content type: anything else is `415 UNSUPPORTED_MEDIA_TYPE`.
2. Shape: a body that is not a JSON object, or that has any field, is `400 INVALID_REQUEST`.
3. The order: the release 7 path rule applies, and a number that is not valid or not stored is
   `404 ORDER_NOT_FOUND`.
4. Already cancelled: `409 ORDER_CANCELLED`.

On success the order number goes into `cancelled_orders` and the answer is `200` with the read
body, `cancelled` true.

### Amend (amended)

After release 7's validation (shape, lines, date, then `404 ORDER_NOT_FOUND`), a cancelled
order is `409 ORDER_CANCELLED` and nothing changes. Then the check runs as above, leaving the
order itself out of the open orders.

### Save (amended)

Unchanged apart from counting open orders and the content type rule.

## API contract changes (C# and Rust, identical)

- New: `POST /api/orders/{orderId}/cancellation`.
- New error codes: `ORDER_CANCELLED` (409) and `UNSUPPORTED_MEDIA_TYPE` (415). The 415 applies
  to save, amend and cancel only.
- `GET /api/orders/{orderId}` gains `cancelled`.
- `POST /api/credit-checks`, `POST /api/orders` and amendments: same bodies, now counting open
  orders.
- `GET /api/products`, `GET /api/customers`: unchanged.

### Delphi command line

- `--cancel <orderId>` with `--db`: output is the read body, exit 3 for `ORDER_NOT_FOUND`, and
  the new exit 4 for `ORDER_CANCELLED`. `--amend` of a cancelled order is also exit 4. Without
  `--db`, `--cancel` is a bad argument (exit 1).
- A plain check (typed or lines) with `--db` counts that file's open orders; without `--db` it
  counts none.
- `--order` output gains `cancelled`.

## Screens

- **Cancel order** button, enabled while a saved order is loaded (after Load order or a
  successful Save order). It cancels and shows `Order {n} cancelled.` The amendment ends; the
  customer and lines stay on the screen.
- **After Save order**, the saved order counts as loaded (`Amending order {n} ({N} lines)`), so
  the button reads Save amendment.
- **After a saved amendment** the order stays loaded (amending release 7, where a saved
  amendment ended the amendment): the original becomes the newly saved lines, the label shows
  their count, and Save amendment and Cancel order stay available. So no click on either
  screen can save the same order twice.
- **Loading a cancelled order** fills in its customer and lines but does not start an
  amendment. It shows `Order {n} is cancelled.` Save order then saves those lines as a new
  order.
- An amend or cancel answered `ORDER_CANCELLED` (for example, cancelled from another window)
  shows `Order {n} is cancelled.` and ends the amendment.
- Results show the texts above. Neither screen computes open orders; the browser page shows
  what the API returns, and the Delphi form uses its own database through the same units as the
  command line.

## Shared order scenarios (`spec/order-scenarios.json`)

### Amendments to OS-01 to OS-12 (dated 4 December 2026, recorded in the file)

- Every read body gains `"cancelled": false`.
- OS-03.2, OS-12.2 and OS-12.3 now run with order 1 (P001 × 20, $210.00) open:
  `availableCreditCents` 279000 and the text gains ` ($210.00 on open orders)`. OS-12.2's
  shortfall grows with it, from 1080000 to 1101000 (P004 × 6 is $13,800.00): `Held: order
  exceeds available credit of $2,790.00 ($210.00 on open orders) by $11,010.00. There is also
  not enough stock of P004 (6 ordered, 4 available).` (no stock note: P004 has no open
  quantity). Allocations are unchanged (40 of P001 is left for OS-03's 12 + 8). The throwaway
  script recomputes every field of these steps, not only the ones named here.
- OS-05 to OS-08 amend their only order, which is left out, so they are unchanged apart from
  reads.

### New step kinds

- `check`: a plain `POST /api/credit-checks` (typed or lines). On Delphi, a plain check with
  the scenario's `--db`. Expected status 200 and the 20-field body.
- `cancel` (with `orderId`): status 200, 404 or 409. The Delphi checker maps exit 4 to `409`.

### New scenarios

All use C002 as of 2026-12-01 unless noted. Amounts follow the catalogue: P001 is $12.00,
$10.50 from 10 and $9.00 from 50, 60 available; P003 is $19.99, 9999 available.

| Scenario | Steps → expected |
|---|---|
| OS-13 a plain check counts open orders | save P001 "20" → 201 order 1; check typed "2800.00" → 200 hold, available 279000, shortfall 1000, `Held: order exceeds available credit of $2,790.00 ($210.00 on open orders) by $10.00.` |
| OS-14 a second save is held for credit | save P003 "100" → 201 order 1 (199900); save P003 "60" → 200 saved false, hold, available 100100, shortfall 19840, `Held: order exceeds available credit of $1,001.00 ($1,999.00 on open orders) by $198.40.`; read 2 → 404 |
| OS-15 open orders hold back stock | save P001 "40" → 201 order 1 (42000); save P001 "21" → 200 saved false, hold, allocated 20 short 1, `Held: not enough stock of P001 (21 ordered, 20 available, 40 on open orders).`; save P001 "20" → 201 order 2, `Approved: order is within available credit of $2,580.00 ($420.00 on open orders).` |
| OS-16 another customer's order holds stock, not credit | save C004 P001 "40" → 201 order 1, `Approved: order is within available credit of $2,300.00.`; check C002 lines P001 "21" → 200 hold, available 300000, `Held: not enough stock of P001 (21 ordered, 20 available, 40 on open orders).` |
| OS-17 an amendment does not hold back its own stock | save P001 "55" → 201 order 1 (49500); amend 1 with P001 "58" → 200 saved true, approve, `Approved: order is within available credit of $3,000.00. The amendment adds $27.00.`; read 1 → [P001 58], 52200 |
| OS-18 an amendment does not use its own credit | save P003 "140" → 201 order 1 (279860); amend 1 with P003 "145" → 200 saved true, approve, `… within available credit of $3,000.00. The amendment adds $99.95.`; read 1 → [P003 145], 289855 |
| OS-19 cancelling frees credit and stock | save P001 "40" → 201 order 1; save P001 "21" → 200 saved false (stock); cancel 1 → 200, cancelled true, [P001 40], 42000; save P001 "21" → 201 order 2, `Approved: order is within available credit of $3,000.00.`; read 1 → 200, cancelled true |
| OS-20 a cancelled order stays cancelled | save P001 "20" → 201 order 1; cancel 1 → 200; cancel 1 → 409 ORDER_CANCELLED; amend 1 with P001 "15" → 409 ORDER_CANCELLED; amend 1 with P001 "0" → 400 INVALID_QUANTITY (lines before the order); cancel 5 → 404 ORDER_NOT_FOUND; read 1 → [P001 20], cancelled true |
| OS-21 numbers are not reused | save P001 "20" → 201 order 1; save P003 "5" → 201 order 2; cancel 2 → 200; save P003 "5" → 201 order 3; read 2 → 200, cancelled true |
| OS-22 back orders hold back stock and credit | save P001 "61", allowPartial → 201 order 1 (54900, as OS-04); check lines P001 "1" → 200 hold, available 245100, allocated 0 short 1, `Held: not enough stock of P001 (1 ordered, 0 available, 61 on open orders).` |

Exact bodies (every field) are written in the file by the plan's first task and checked by a
throwaway script against these rules; amounts follow the release 3–7 rules and catalogue.

The new scenarios use only C002 and C004. C004 owes −$300.00 (overpaid, nothing overdue, no
pending payments, one invoice). No quantity sits exactly on a break other than the first, no
product is split across lines, the only partial order (OS-22.1) is the same save as OS-04,
which already passes under demo 5, and no amendment that reaches the check is a reduction
(OS-20's cut is answered 409 first). Open quantities are taken off before allocation (see
Rules), so demo 4's bug sees the same figures as the correct code. So demos 1 to 6 keep their
expected sets: every scenario passes under each of their bugs. (The builder check confirmed
this.)

## Failure demonstrations

### Demos 1 to 6 (existing)

Unchanged, with the same expected failure sets and scripts.

### Demo 7 (C#, existing): a held order is saved anyway

The script is unchanged. Its expectation file is re-derived and given a dated amendment. Under
the bug, held saves are now stored and then count, so later steps in the same scenario change
too. For example, OS-12.3 is now held for credit: $13,800.00 of held P004 is on open orders.
OS-14, OS-15 and OS-19 gain failures the same way (OS-19.4 is numbered 3, not 2, and its
text gains `($220.50 on open orders)`). OS-12.3's text under the bug carries a negative
available credit (−$11,010.00), so the expectation also pins how negative amounts are
written. The plan's first task writes the exact set and the
throwaway script checks it.

### Demo 8 (new, Rust): an order counts against its own amendment

`scripts/demo-own-order-counted-bug.ps1` (port 5194) copies the Rust sources to a scratch
folder. It removes the leaving-out of the amended order (a pinned line, exact text fixed by the
plan and occurring exactly once in the Rust sources), and stops unless the original occurs
exactly once. It builds and starts the API from the copy with a fresh database and
`--allow-reset`, runs the checker against it, and passes only if the failures equal
`spec/demo-own-order-counted-expected.json` exactly. It deletes the copy and stops the API in a
`finally`.

Under the bug, every amendment sees its own order as open. The headline is OS-17.2, held for
stock (`58 ordered, 5 available, 55 on open orders`) instead of approved. OS-18.2 is held for
credit. OS-05 to OS-08's amendments show reduced `availableCreditCents` and, where the text
names available credit, the open-orders note. The plan's first task writes the exact set.

## Checks and scripts

- `check.ps1`:
  - resets each API before the cases as well as before each scenario, so the 102 cases always
    run against an empty database;
  - runs the `check` and `cancel` steps;
  - maps Delphi exit 4 to `409`;
  - reports, for example, `csharp: 102/102 cases, 22/22 scenarios`.
- The self-test and fake command line move in the same commit as the scenarios.
- `check-all.ps1` runs demo 8 after demo 7 and adds port 5194 to its "port must be free" checks.
- CI is unchanged apart from what `check.ps1` now does.
- The README gains a release 8 section, updated "Later releases" and measured results, and its
  stale lines saying hosted CI has not been run for releases 6 and 7 are corrected: it has run,
  and both jobs passed.

## Build order and done

1. Scenarios and checker: the dated amendment to OS-01 to OS-12, OS-13 to OS-22, the `check`
   and `cancel` steps, exit 4, reset before the cases, demo 7's re-derived expectation file,
   demo 8's expectation file, the self-test and fake command line. Leaves all three
   implementations failing the new scenarios until they catch up; the self-test stays green.
2. Delphi: `cancelled_orders`, open-order totals and quantities, checks that count them (inside
   the write transaction for save and amend), `--cancel`, plain checks with `--db`, exit 4,
   tests. Demos 3 and 6 pass unchanged.
3. Delphi form: Cancel order, loaded after save, loading a cancelled order.
4. C#: the same, plus the cancellation endpoint, 415 and 409, tests. Demos 1, 4 and 7 pass with
   their (demo 7: re-derived) sets.
5. Rust: the same. Demos 2 and 5 pass unchanged.
6. Demo 8 (Rust).
7. Browser page: the same screen changes.
8. `check-all.ps1`, CI, README: release 8 scope, dated measured results, all eight demos, new
   screenshots.

Release 8 is done when `check-all.ps1` reports 102/102 cases and 22/22 scenarios for each of
Delphi, C# and Rust on this machine, all eight demos pass with exactly their expected failure
sets, and CI is green for C# and Rust on the same.

## Left to the builder

- Internal structure: where the open-order queries live in each stack and how the checks
  receive the figures, as long as the release 1–6 rules are reused unchanged and each demo hook
  line still occurs once.
- The exact pinned Rust line for demo 8 and the exact text of new command-line messages (fixed
  in the plan, then never changed).
- Button placement and styling, keeping the screen texts above.
