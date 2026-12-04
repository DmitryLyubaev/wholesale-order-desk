# Release 10: list a customer's saved orders (design)

Date: 5 December 2026. Status: direction proposed by Claude after release 9; Dmitry chose to
build it, chose to show a date for each order, and chose the order's as-of date as that date.
Builds on: the release 1–9 designs in this folder, last
`docs/superpowers/specs/2026-12-04-amendment-preview-design.md` (release 9). Everything they
specify still holds unless this document amends it.

## Intent

Since release 7 a clerk can load and amend a saved order, since release 8 cancel it, and since
release 9 preview an amendment. Every one of those starts with typing the order's number into "Order number". The
clerk on the phone rarely has it: the customer says "the tomatoes order from Tuesday".

Release 10 lists the selected customer's saved orders on both screens, each with its date, its
state (open or cancelled), its total and its lines, newest first. Picking one loads it exactly as
typing its number and pressing Load order does today.

This shows the "add one feature, port it twice, prove parity" pattern a tenth time, adds the
first change to the stored order's shape since release 8 (a new column, with older files still
readable), and adds a tenth failure demonstration, against C#.

## Goals

- Each saved order carries an order date: the as-of date of the check that saved it.
- A read-only list of one customer's saved orders, open and cancelled, newest first, in C#, Rust
  and the Delphi command line, identical across the three.
- A "Saved orders" drop-down on the Delphi form and the browser page that loads the picked order.
- Order files written before release 10 keep working: their orders are listed with no date.
- New shared order scenarios, with expected results written down before the code, run against
  Delphi, C# and Rust.
- A tenth failure demonstration ("orders listed by number, not by date"), against C#.

## Non-goals

- Paging, searching, filtering by state, or sorting by any other column.
- A time of day, a "last amended" date, or any history of amendments.
- Showing the order date anywhere but the list (the saved-order read, the save, amend, preview
  and cancel answers are unchanged).
- Any change to `POST /api/credit-checks`, the 102 shared cases, or OS-01 to OS-27.
- Editing or back-filling the date of an order saved before release 10.

## Anti-goals

- A list that disagrees with what loading the order shows: the same total, lines and state.
- An order of one customer appearing in another customer's list.
- Losing or refusing an order file written by releases 7 to 9.
- An amendment that changes an order's date.
- Any change to any existing answer: the 102 cases, the 27 scenarios, and demos 1 to 9 keep
  exactly their expected failure sets.
- The same anti-goals as before: no drifting ports, no workplace material, Gmail identity only,
  repository private until Dmitry approves publication.

## Approaches considered

**Whether to show a date** (Dmitry's choice): yes. A clerk looks for "the one from Tuesday".
Without a date the list could show only number, state, total and lines.

**Where the date comes from** (Dmitry's choice):

1. **The order's as-of date (picked).** Every save already carries one (today unless the clerk
   changes "As of"). It is predictable, so the shared scenarios check it exactly, and no stack
   needs a clock it can be told about. The list calls it "Order date", not "Saved", because a
   clerk who back-dates "As of" gets that earlier date.
2. The real clock at the moment of saving. Rejected: the scenarios cannot predict it, so either
   the checker ignores the date or each stack needs a test-only "today is" setting.

**How the clerk picks** (Claude's proposal, agreed by Dmitry): a drop-down, not a table. The
Delphi form drivers may only select drop-down items (`CB_SETCURSEL` with `CBN_SELCHANGE`); they
cannot select list rows. A drop-down on both screens keeps them alike and lets both be driven by
script.

**Builder's calls (Claude's), recorded here:**

- The route is `GET /api/customers/{customerId}/orders`: the list belongs to a customer, as the
  customers route already does.
- The saved-order read (`GET /api/orders/{orderId}`) is unchanged. The checker rejects unexpected
  fields, so adding `orderDate` there would re-derive every read step of OS-01 to OS-27 for no
  benefit to the screens, which take the date from the list.
- The date is stored as ISO text (`YYYY-MM-DD`) in a nullable column, as the request carries it.
- The tenth demonstration runs against C#, continuing the rotation (C#, Rust, Delphi, ...).
- No new dependencies.

## Rules

### Order date (new)

- A save stores the as-of date the check used: the request's `asOfDate`, or today (UTC) when it
  is absent, exactly as the check resolves it.
- An amendment keeps the stored date, whatever its own as-of date. A cancellation keeps it too.
- An order stored before release 10 has no date.
- The date is not part of any check: credit, stock, overdue and open-order rules are unchanged.

### Older order files

Opening an order file that has no date column adds it (nullable, so every existing order has no
date). Nothing else in the file changes. Opening a release 10 file again changes nothing. Release
9 programs are not required to open a release 10 file, but SQLite's added column does not stop
them reading it.

### Listing (new)

`GET /api/customers/{customerId}/orders` answers `200` with an array, one element per stored
order of that customer, open and cancelled (held saves store nothing, so they never appear):

```json
[
  { "orderId": 3, "orderDate": "2026-12-03", "cancelled": false, "orderTotalCents": 19990,
    "lines": [ { "productId": "P003", "quantity": 10 } ] },
  { "orderId": 1, "orderDate": null, "cancelled": true, "orderTotalCents": 21000,
    "lines": [ { "productId": "P001", "quantity": 20 } ] }
]
```

- `cancelled`, `orderTotalCents` and `lines` (in line order) are exactly what the saved-order read
  of that order answers. `orderDate` is the stored date, or `null`.
- Order: newest date first; orders with no date after every dated order; on the same date (or
  both undated), the higher order number first.
- A customer with no stored orders answers `200` with `[]`.
- An unknown customer id answers `404 CUSTOMER_NOT_FOUND` with the existing message. The id is
  matched as the existing customer lookup matches it.
- The order, its lines and its state come from one snapshot, so a list taken during a save or a
  cancel shows each order either before or after it. C# and Rust use a read (deferred)
  transaction and take no write lock; Delphi, whose store has only write transactions, reads
  the list in one SELECT statement, as its open-orders read already does.

### Delphi command line

- `--orders <customerId>` with `--db`: prints the same array and exits 0 (also for `[]`); an
  unknown customer exits 3. `--orders` without `--db`, or combined with `--save`, `--amend`,
  `--order`, `--cancel` or a plain check, is a bad argument (exit 1).

## API contract changes (C# and Rust, identical)

- New: `GET /api/customers/{customerId}/orders` as above. No new error codes.
- Everything else unchanged, including the saved-order read.

## Screens

- **Saved orders** drop-down, under the customer, on both screens. Each item reads, for example:
  `3 · 3 Dec 2026 · open · $199.90 · P003 × 10`. An undated order shows `—` for the date. An
  order with more than two lines shows the first two and `+n more`. A cancelled order says
  `cancelled` instead of `open`.
- The first item is a prompt (`Pick a saved order`), selected whenever nothing has been picked.
  With no orders it reads `No saved orders`, and the drop-down is disabled.
- Picking an order puts its number in the Order number box and loads it exactly as Load order
  does, with every message and state of release 7 to 9 (a cancelled order fills the screen and
  starts no amendment). Then the drop-down returns to the prompt.
- The list is fetched again when the customer changes, after a save that stored an order, an
  amendment that saved, a cancellation, and a Load that answered (so a list gone stale shows the
  truth again). Typing a number and pressing Load order still works.
- On the browser page fetching the list is an order request: the page is locked while it is in
  flight, as for save, amend, preview, cancel and load. If the list cannot be fetched, the
  drop-down shows `Saved orders unavailable` and is disabled; nothing else changes. The Delphi
  form reads its own store and blocks during the read.
- The date is shown as `D Mon YYYY` with English month abbreviations (`3 Dec 2026`), by a fixed
  formatter on each screen, never the Windows or browser locale (Claude's call: neither screen
  shows a date as text today; the As-of pickers follow the locale).

## Shared order scenarios (`spec/order-scenarios.json`)

The file gains OS-28 to OS-30 and a dated amendment entry (5 December 2026) saying so. OS-01 to
OS-27 are unchanged.

### New step kind

- `list` (with `customerId`): `GET /api/customers/{customerId}/orders`. On Delphi,
  `--orders <customerId>` with the scenario's `--db`. Expected status 200 or 404, and for 200
  the array.

### New scenarios

All saves approve; C002 has a $3,000.00 limit and owes nothing. P001 is $12.00, $10.50 from 10,
$9.00 from 50, 60 available; P003 is $19.99, 9999 available.

| Scenario | Steps → expected |
|---|---|
| OS-28 newest date first, not newest number | save C002 P001 "20" as of 2026-12-01 → order 1; save C002 P003 "10" as of 2026-12-03 → order 2; save C002 P001 "15" as of 2026-12-02 → order 3; list C002 → [2 (2026-12-03), 3 (2026-12-02), 1 (2026-12-01)], all open, with their totals and lines |
| OS-29 same date: higher number first; cancelled orders stay listed | save C002 P003 "5" as of 2026-12-02 → order 1; save C002 P003 "6" as of 2026-12-02 → order 2; cancel 1 → 200; list C002 → [2 open, 1 cancelled], both 2026-12-02 |
| OS-30 a customer's list holds only that customer's orders | save C002 P003 "4" as of 2026-12-01 → order 1; save C004 P003 "5" as of 2026-12-01 → order 2 (9995, `Approved: order is within available credit of $2,300.00.`); list C002 → [1]; list C004 → [2]; list C003 → []; list C099 → 404 CUSTOMER_NOT_FOUND |

Exact bodies (every field) are written in the file by the plan's first task and checked by a
throwaway script against these rules. (The builder check confirmed the amounts and that every
save approves. C004 is the only other customer whose save approves under every existing demo
bug: no pending payments, its one invoice fully paid, available credit $2,300.00.)

The rule that an amendment keeps the date, and the undated orders of an older file, are proven
by unit tests in each stack, not by scenarios: scenarios start from an empty file, and an
amendment step would move demo 8's set (it counts the amended order against itself).

Why demos 1 to 9 keep their sets (for the builder check to confirm): the new scenarios store no
held order (demo 7), amend or preview nothing (demos 6, 8, 9), use one line per order (demo 4)
on quantities off P001's breaks of 10 and 50 (demo 3), and stay far inside stock and credit
with no `allowPartial` (demo 5); C002 has no payments or invoices and C004 has no pending
payment and a fully paid invoice, so the pending-payment and payment-allocation rules do not
change their answers (demos 1 and 2). The builder check confirmed every set.

## Failure demonstrations

### Demos 1 to 9 (existing)

Unchanged, with the same expected failure sets and scripts.

### Demo 10 (new, C#): orders listed by number, not by date

`scripts/demo-listed-by-number-bug.ps1` copies the C# sources to a scratch folder and changes one
pinned line (exact text fixed by the plan, occurring exactly once in the C# sources) so that the
list is ordered by order number alone, newest number first. It stops unless the original occurs
exactly once, runs the API from the copy on its own port, runs the checker against it, and passes
only if the failures equal `spec/demo-listed-by-number-expected.json` exactly. It deletes the copy
in a `finally`.

Under the bug the headline is OS-28: the list reads [3, 2, 1] instead of [2, 3, 1]. OS-29
(same date) and OS-30 are unaffected. The plan's first task writes the exact set. The demo uses
port 5193, the next below the existing demos' 5194 to 5199.

## Checks and scripts

- `check.ps1` runs the `list` step and reports, for example, `csharp: 102/102 cases, 30/30
  scenarios`. The self-test and fake command line move in the same commit as the scenarios.
- `check.ps1` accepts an array body for a `list` step (today it accepts only objects), keeping
  `[]` and one-element arrays as arrays.
- `check-all.ps1` runs demo 10 after demo 9, checks port 5193 is free as for the other demo
  ports, and adds command-line steps asserting that `--orders` without `--db` and `--orders`
  with `--save` each exit 1. The Delphi parser needs an explicit rule for this: today
  `--orders C002` without `--db` is read as a plain check and exits 2.
- CI is unchanged apart from what `check.ps1` now does.
- The README gains a release 10 section, updated "Later releases", measured results, and two
  screenshots.

## Build order and done

1. Scenarios and checker: OS-28 to OS-30 with the dated amendment entry, the `list` step, demo
   10's expectation file, the self-test and fake command line.
2. Delphi store and command line: the date column (added to older files), the date on save and
   not on amend, the list, `--orders`, tests (including an older file and an amendment).
3. Delphi form: the Saved orders drop-down.
4. C#: the same store changes, the route, tests. Demos 1, 4 and 7 pass unchanged.
5. Rust: the same. Demos 2, 5 and 8 pass unchanged.
6. Demo 10 (C#).
7. Browser page: the Saved orders drop-down.
8. `check-all.ps1`, README: release 10 scope, dated measured results, all ten demos, new
   screenshots.

Release 10 is done when `check-all.ps1` reports 102/102 cases and 30/30 scenarios for each of
Delphi, C# and Rust on this machine, all ten demos pass with exactly their expected failure sets,
and CI is green for C# and Rust on the same.

## Left to the builder

- Internal structure: where each stack keeps the list query and how it adds the column to older
  files, as long as each demo hook line still occurs once.
- The exact pinned C# line for demo 10, its port, and the exact text of new command-line
  messages (fixed in the plan, then never changed).
- Drop-down placement and styling, keeping the item texts above.
