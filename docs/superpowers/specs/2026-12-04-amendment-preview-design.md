# Release 9: preview an amendment (design)

Date: 4 December 2026. Status: direction proposed by Claude after release 8 (Check was disabled
while a saved order is loaded); Dmitry chose to build it and chose the separate preview route.
Builds on: the release 1–8 designs in this folder, last
`docs/superpowers/specs/2026-12-04-open-orders-design.md` (release 8). Everything they specify
still holds unless this document amends it.

## Intent

Since release 8, Check is disabled while a saved order is loaded. A plain check would count the
loaded order as open while an amendment leaves it out, so the two could disagree. The clerk's
only way to see what a change to a saved order would do is Save amendment, which saves at once
if the answer is approve.

The clerk is often on the phone with the customer: "If I bump that order to 140, will it still
go through?" Release 9 lets the clerk load the order, change the lines and press Check. The
answer is exactly what Save amendment would answer at that moment, and nothing is saved. Only
when the customer says "yes, do it" does the clerk press Save amendment.

This shows the "add one feature, port it twice, prove parity" pattern a ninth time, and adds a
ninth failure demonstration, against Delphi.

## Goals

- A preview of an amendment to a saved order: the same request, the same validation in the same
  order, the same check with the order itself left out of the open orders, and the same answer
  as an amendment, except that nothing is ever written and `saved` is always false.
- Check works again on both screens while a saved order is loaded, and previews.
- The Delphi command line can preview.
- New shared order scenarios, with expected results written down before the code, run against
  Delphi, C# and Rust.
- A ninth failure demonstration ("a preview saves the amendment"), against Delphi.

## Non-goals

- Drafts, saved previews, or comparing several tries. Nothing new is stored.
- Any change to `POST /api/credit-checks`: its request, its 20-field body and the 102 shared
  cases stay exactly as they are.
- Any change to save, amend, cancel or read, or to the 22 existing order scenarios.
- Holding stock or credit for a preview. A preview's answer is true when it is given; Save
  amendment checks again.
- Changing the release 6 "Start amendment", which still checks against the lines typed as the
  original and counts every open order.

## Anti-goals

- A preview that writes anything, under any answer.
- A preview that disagrees with the amendment it previews: for the same order, lines, date and
  `allowPartial`, with nothing changed in between, the preview's `result` equals the amendment's
  `result` field for field.
- Any change to any existing answer: the 102 cases, the 22 scenarios, and demos 1 to 7 keep
  exactly their expected failure sets.
- The same anti-goals as before: no drifting ports, no workplace material, Gmail identity only,
  repository private until Dmitry approves publication.

## Approaches considered

**Where the preview lives** (Dmitry's choice):

1. **A separate route on the order, `POST /api/orders/{orderId}/amendment-checks` (picked).** It
   takes an amendment's body and runs the amendment's path without the write. It cannot disagree
   with Save amendment, the credit-check contract is untouched, and a missing or cancelled order
   gets the same 404 or 409 as an amendment.
2. Teaching the plain credit check to leave an order out (an order number to exclude, plus the
   loaded lines as `originalLines`). Rejected: it changes a contract unchanged since release 1,
   and the screen would supply the original itself, so a preview after someone else amended the
   order would check against stale lines.
3. A `preview` flag on the amendment endpoint. Rejected: a write endpoint that sometimes does not
   write; a screen that forgets the flag saves by accident, the opposite of a preview.

**Builder's calls (Claude's), recorded here:**

- The route name `amendment-checks` follows `credit-checks`: a check, not an amendment.
- The preview follows the amendment's content-type rule (`415` unless `application/json` as
  release 8's follow-up defines it). It writes nothing, but it is an order route with an
  amendment's body, and one rule for every order route is simpler to state and test.
- The answer has the amendment's shape, `{ "orderId": n, "saved": false, "result": {…} }`, with
  status `200` whatever the decision, so a client reads previews and amendments the same way.
- On the screens the button keeps its name, Check. While an order is loaded, the amendment label
  already says which order the check is about.
- The ninth demonstration runs against Delphi, continuing the rotation (C#, Rust, Delphi, C#,
  Rust, Delphi, C#, Rust, Delphi).
- No new dependencies.

## Rules

### Preview (new)

`POST /api/orders/{orderId}/amendment-checks` with an amendment's body:

```json
{ "lines": [ { "productId": "P001", "quantity": "58" } ], "asOfDate": "2026-12-01" }
```

(`asOfDate` and `allowPartial` optional, as for an amendment.)

Validation order, the amendment's exactly:

1. Content type: anything else is `415 UNSUPPORTED_MEDIA_TYPE`.
2. Shape: the amendment's shape rule and message (`400 INVALID_REQUEST`).
3. Lines priced (`400` with the line errors), then the date (`400 INVALID_AS_OF_DATE`).
4. The order: the release 7 path rule; not valid or not stored is `404 ORDER_NOT_FOUND`.
5. Cancelled: `409 ORDER_CANCELLED`.
6. The customer, as for an amendment.
7. The check: the stored lines priced as the original, the release 6 amendment rules, and open
   orders counted with this order left out (release 8).

The answer is `200` with `{ "orderId": n, "saved": false, "result": {…} }`, where `result` is
the body an amendment with the same request would return at that moment. Nothing is written,
whatever the decision.

**Reading.** The order, its lines and the open orders are read in one transaction, so they come
from one snapshot. C# and Rust use a read (deferred) transaction and take no write lock. Delphi
may use its write transaction and roll it back, or any other way that reads one snapshot and
writes nothing; the builder chooses.

**Sharing the amendment's code.** Each stack runs the preview and the amendment through the same
code for steps 2 to 7, with the write as the only difference, so the two cannot drift. Whether
the preview writes must not depend on the amendment's save decision: a preview never reaches the
write at all. (In C#, demo 7's hook sits in the helper that decides whether an amendment is
saved; if a preview consulted it, held previews would be stored under demo 7's bug and its set
would change.)

## API contract changes (C# and Rust, identical)

- New: `POST /api/orders/{orderId}/amendment-checks`. Error codes as for an amendment; no new
  codes.
- Everything else unchanged.

### Delphi command line

- `--amend <orderId> --preview --line <productId> <quantity> ...` with `--db`: the same output
  and exit codes as `--amend` (2 for a 400, 3 for `ORDER_NOT_FOUND` or `CUSTOMER_NOT_FOUND`, 4
  for `ORDER_CANCELLED`, 0 for an answer, held or approved), with `saved` false and nothing
  written.
- `--preview` without `--amend` is a bad argument (exit 1), as is `--amend` without `--db`. The
  parser reads arguments by position, so it needs an explicit rule for this: today `--preview`
  in the customer position would be read as a customer id and exit 3.

## Screens

- **Check while a saved order is loaded** (amending release 8, where it was disabled): enabled
  again, and it previews. It sends exactly what Save amendment would send (the order number and
  the lines, date and allow-partial setting on the screen) and shows the result as a check does.
  The saved-message line reads `Preview of order {n}: nothing was saved.`
- Check is enabled exactly when Save amendment is (for example, not with no lines on the
  screen), so a loaded order never falls back to the typed-total plain check (Claude's call).
- The order stays loaded and the amendment label is unchanged after a preview.
- A preview answered `ORDER_CANCELLED` shows `Order {n} is cancelled.` and one answered
  `ORDER_NOT_FOUND` shows the release 8 text for a missing order; both end the amendment, as for
  Save amendment.
- With no saved order loaded, Check is the plain credit check, as before. A cancelled order that
  was loaded is not an amendment (release 8), so Check is the plain check there too.
- On the browser page a preview is an order request: every input and button is locked while it
  is in flight, as for save, amend, cancel and load. The Delphi form blocks during its call.
- The README's release 8 advice ("to see an amendment of a saved order, load it and use Save
  amendment") is replaced by the preview.

## Shared order scenarios (`spec/order-scenarios.json`)

The file gains OS-23 to OS-27 and a dated amendment entry (4 December 2026) saying so. OS-01 to
OS-22 are unchanged.

### New step kind

- `preview` (with `orderId` and an amendment's request): `POST
  /api/orders/{orderId}/amendment-checks`. On Delphi, `--amend <orderId> --preview` with the
  scenario's `--db`. Expected status 200, 400, 404 or 409, and for 200 the
  `{ orderId, saved, result }` body.

### New scenarios

All use C002 as of 2026-12-01. P001 is $12.00, $10.50 from 10 and $9.00 from 50, 60 available;
P003 is $19.99 with no breaks, 9999 available. C002 has a $3,000.00 limit and owes nothing.

| Scenario | Steps → expected |
|---|---|
| OS-23 a preview answers as the amendment would, and changes nothing | save P001 "55" → 201 order 1 (49500); preview 1 with P001 "58" → 200 saved false, approve, `Approved: order is within available credit of $3,000.00. The amendment adds $27.00.`; read 1 → [P001 55], 49500; amend 1 with P001 "58" → 200 saved true, the same `result` as the preview; read 1 → [P001 58], 52200 |
| OS-24 a held preview | save P003 "140" → 201 order 1 (279860); preview 1 with P003 "160" → 200 saved false, hold, available 300000, shortfall 19840, `Held: order exceeds available credit of $3,000.00 by $198.40. The amendment adds $399.80.`; read 1 → [P003 140], 279860 |
| OS-25 a preview counts the other open orders, not its own | save P003 "100" → 201 order 1 (199900); save P003 "20" → 201 order 2 (39980), `Approved: order is within available credit of $1,001.00 ($1,999.00 on open orders).`; preview 2 with P003 "60" → 200 saved false, hold, available 100100, shortfall 19840, `Held: order exceeds available credit of $1,001.00 ($1,999.00 on open orders) by $198.40. The amendment adds $799.60.`; read 2 → [P003 20], 39980 |
| OS-26 a preview of a cancelled or missing order | save P001 "20" → 201 order 1; cancel 1 → 200; preview 1 with P001 "15" → 409 ORDER_CANCELLED; preview 1 with P001 "0" → 400 INVALID_QUANTITY (lines before the order); preview 7 with P001 "15" → 404 ORDER_NOT_FOUND |
| OS-27 a preview holds back nothing | save P001 "40" → 201 order 1 (42000); preview 1 with P001 "60" → 200 saved false, approve, `Approved: order is within available credit of $3,000.00. The amendment adds $120.00.`; save P001 "20" → 201 order 2, `Approved: order is within available credit of $2,580.00 ($420.00 on open orders).`; read 1 → [P001 40], 42000 |

(The builder check confirmed these amounts and texts, after correcting OS-24's amendment amount
to $399.80, and confirmed that demos 1 to 7 keep their sets.)

Exact bodies (every field) are written in the file by the plan's first task and checked by a
throwaway script against these rules; amounts follow the release 3–8 rules and catalogue. The
throwaway script also checks that each approved or held preview's `result` equals what the
amendment with the same request would return in that state.

Why demos 1 to 7 keep their sets (for the builder check to confirm): the new scenarios use only
C002 (no pending payments, no invoices, so nothing overdue), one line per order, no quantity on
a price break (P001's breaks are 10 and 50; the quantities are 15, 20, 40, 55, 58 and 60, and
P003 has one price), no `allowPartial`, no amendment that reduces an order, and no held save or
held amendment (the only holds are previews, which write nothing under any bug).

## Failure demonstrations

### Demos 1 to 7 (existing)

Unchanged, with the same expected failure sets and scripts.

### Demo 8 (Rust, existing): an order counts against its own amendment

The script is unchanged. Its expectation file is re-derived and given a dated amendment: the
preview shares the amendment's leaving-out, so under the bug the new scenarios' previews (and
OS-23's amendment) count their own order too. The headline stays OS-17.2. The plan's first task
writes the exact set.

### Demo 9 (new, Delphi): a preview saves the amendment

`scripts/demo-preview-saves-bug.ps1` copies the Delphi sources to a scratch folder and changes
one pinned line (exact text fixed by the plan, occurring exactly once in the Delphi sources) so
that a preview commits an approved amendment instead of writing nothing. It stops unless the
original occurs exactly once, builds the command line from the copy, runs the checker against
it, and passes only if the failures equal `spec/demo-preview-saves-expected.json` exactly. It
deletes the copy in a `finally`.

Under the bug the headline is OS-27: the preview stores P001 × 60, so the next save of P001 × 20
is held for stock (`0 available, 60 on open orders`) and order 1 reads back as 60. OS-23's read
after the preview fails the same way, and its amendment then reads `The amendment leaves the
total unchanged.` Held previews (OS-24,
OS-25) are unaffected. The plan's first task writes the exact set.

## Checks and scripts

- `check.ps1` runs the `preview` step and reports, for example, `csharp: 102/102 cases, 27/27
  scenarios`. The self-test and fake command line move in the same commit as the scenarios.
- `check-all.ps1` runs demo 9 after demo 8 and adds a command-line step asserting that
  `--preview` without `--amend` exits 1.
- CI is unchanged apart from what `check.ps1` now does.
- The README gains a release 9 section, updated "Later releases", measured results, and the
  release 8 text about Check being disabled marked as changed by release 9.

## Build order and done

1. Scenarios and checker: OS-23 to OS-27 with the dated amendment entry, the `preview` step,
   demo 8's re-derived expectation file, demo 9's expectation file, the self-test and fake
   command line. Leaves all three implementations failing the new scenarios until they catch up.
2. Delphi: the preview through the amendment's code, `--amend … --preview`, tests.
3. Delphi form: Check previews while an order is loaded.
4. C#: the route, sharing the amendment's code, tests (including that a preview writes nothing
   under approve and hold). Demos 1, 4 and 7 pass unchanged.
5. Rust: the same. Demos 2 and 5 pass unchanged; demo 8 passes with its re-derived set.
6. Demo 9 (Delphi).
7. Browser page: Check previews while an order is loaded.
8. `check-all.ps1`, README: release 9 scope, dated measured results, all nine demos, new
   screenshots.

Release 9 is done when `check-all.ps1` reports 102/102 cases and 27/27 scenarios for each of
Delphi, C# and Rust on this machine, all nine demos pass with exactly their expected failure
sets, and CI is green for C# and Rust on the same.

## Left to the builder

- Internal structure: how each stack shares the amendment's path between amend and preview, as
  long as the write is the only difference and each demo hook line still occurs once.
- The exact pinned Delphi line for demo 9 and the exact text of new command-line messages (fixed
  in the plan, then never changed).
- How Delphi reads the preview's snapshot (see Rules).
- Button placement and styling, keeping the screen texts above.
