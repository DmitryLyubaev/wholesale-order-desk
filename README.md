# Wholesale Order Desk

A personal portfolio project: one small business application, built first in Delphi and then
ported to C# and Rust, with one frozen set of 102 synthetic cases and, since release 7, a set of
order scenarios (39 as of release 11), on which all three show identical answers. Every later
feature is added to the same three applications.

## Release 1: customer credit check

A clerk picks a fictional customer, enters a proposed order total, and sees the available credit,
an approve or hold decision, and the reason. Nothing is saved; release 1 only checks credit.
Release 3 adds order lines; see below.

- Delphi 10.2 desktop app (VCL), with the rules in their own unit and a command-line entry point
  over the same rules for automated checks (release 3 makes its `--products` option required).
- C# (ASP.NET Core minimal API, .NET 10) and Rust (Axum) JSON APIs with an identical contract.
- One plain browser page (`web/`) served by both APIs, with a C# / Rust switch.
- `spec/credit-check-cases.json`: release 1's original cases, CC-01 to CC-21 (13 successful checks
  and 8 error cases), run against all three. The file has since been extended and amended; see
  releases 3 to 5 below for its later contents.
- All money is whole cents in 64-bit integers. All data (`data/customers.json`) is synthetic.

The rules, cases and API contract are in
[docs/superpowers/specs/2026-11-29-credit-check-design.md](docs/superpowers/specs/2026-11-29-credit-check-design.md).

## Release 2: overdue-invoice hold

A customer with an invoice more than 30 days past due is held even when credit is left. The
clerk sees every reason that applies.

- **Overdue rule.** Every invoice has a `dueDate`. An invoice is overdue when its unpaid amount is
  above 0 and it is more than 30 days past due (30 days does not hold, 31 does).
- **Oldest-first allocation.** Cleared payments pay open invoices in (`dueDate`, `id`) order, so
  "overdue" means genuinely unpaid. Allocation is computed, not stored. Pending payments are never
  allocated.
- **Both reasons.** The response carries `holdReasons` (`OVERDUE_INVOICE`, then
  `EXCEEDS_AVAILABLE_CREDIT`), `overdueCents`, `oldestOverdueInvoiceId` and `oldestOverdueDays`
  (15 fields in all; release 3 adds a 16th, `lines`). `reasonCode` is the first reason, so release 1 clients keep working.
- **As-of date.** Every check has an `asOfDate` (`YYYY-MM-DD`, real Gregorian date, year 1 to 9999).
  Both screens and the command line (`--as-of`) take it; a malformed date is `INVALID_AS_OF_DATE`.
  If it is omitted, all three implementations use the **UTC** calendar date (the original design
  said local date; Rust's standard library has no local time zone). The screens send the local date
  explicitly, so a clerk does not see the difference. Only the one shared case without a date
  (CC-28) uses the default, and its answer does not depend on the date.
- **Cases.** `spec/credit-check-cases.json` defined 38 cases as of release 2 (23 successful checks and 15 errors).
  CC-01 to CC-21 were amended on 29 November 2026 to carry `asOfDate` 2026-12-01 and the four new
  fields; their decisions, amounts and reason texts are unchanged. The amendment is recorded in the
  file's `amendments` entry.
- One new synthetic customer (C007); `data/customers.json` invoices gained due dates.

The rules, cases and API contract are in
[docs/superpowers/specs/2026-11-29-overdue-hold-design.md](docs/superpowers/specs/2026-11-29-overdue-hold-design.md).

## Release 3: quantity pricing

The clerk can build the order from products and quantities instead of typing a total. Each
product has quantity price breaks, and the priced total goes through the existing credit and
overdue checks unchanged.

- **Catalogue.** `data/products.json` holds five synthetic products (P001 to P005, as of release 3; release 4 adds P006),
  each with quantity price breaks. P003 and P005 have a single break, so no discount ever applies.
  Duplicate keys inside `data/products.json` (and `data/customers.json`) are not supported and
  may be read differently by the three implementations. An `availableQuantity` written as `-0` is
  accepted as 0 by Delphi and C# but rejected by Rust (serde_json parses `-0` as a float); the
  shipped data does not use it.
- **Whole-line break pricing.** Every unit gets the price of the highest break the quantity
  reaches, so 10 units can cost less than 9 (CC-40 and CC-41).
- **Combined lines.** Quantities of the same product are added up first, and every line of that
  product gets the price the combined quantity reaches, so the price does not depend on how the
  clerk split the order (CC-46, CC-47). The lines stay as entered.
- **Contract.** The request may carry `lines` (`productId`, `quantity` as a string of 1 to 4 ASCII
  digits, 1 to 9999) instead of `orderTotal`; the response carries `lines` with the priced
  quantity, unit price, break and line total, or `null` for a typed total. `GET /api/products`
  (C# and Rust) lists the catalogue. New errors: `INVALID_QUANTITY` and `UNKNOWN_PRODUCT`.
- **Typed total still accepted.** The API and both screens still take a typed order total, so no
  release 1 or 2 client breaks.
- **Command line.** The Delphi command line gains a required `--products` option and a
  repeatable `--line <productId> <quantity>`. Its only caller is the checker.
- **Screens.** The Delphi form and the browser page both have lines controls. The browser page
  never computes a price; it shows what the API returns.
- **Cases.** As of release 3, `spec/credit-check-cases.json` defined 66 cases (36 successful checks and 30
  errors). CC-01 to CC-38 gained `"lines": null` in a second dated amendment (30 November 2026,
  recorded in the file's `amendments` entry); their decisions, amounts and reason texts are
  unchanged. CC-39 to CC-66 are new.

The rules, cases and API contract are in
[docs/superpowers/specs/2026-11-30-quantity-pricing-design.md](docs/superpowers/specs/2026-11-30-quantity-pricing-design.md).

## Release 4: stock allocation

An order built from lines is now also checked against the goods on hand. Each product has a
quantity available, every line is allocated from it, and an order that asks for more than is
available is held, with the shortfall listed beside any credit and overdue reasons.

- **One figure per product.** Each catalogue product has `availableQuantity` (0 to 9999), fixed
  synthetic data. Nothing is reserved or saved, and a check never reduces it.
- **Lines filled in entry order.** For each product the available quantity is used up by its lines
  in the order the clerk entered them: each line gets the smaller of its quantity and what is
  left, and the rest is short. Earlier lines are filled first, so splitting a product across lines
  cannot get round a stock hold (CC-69, CC-75).
- **New hold reason.** `INSUFFICIENT_STOCK` comes last in `holdReasons`, after `OVERDUE_INVOICE`
  and `EXCEEDS_AVAILABLE_CREDIT`. The clerk text adds `Held: not enough stock of P001 (61 ordered,
  60 available).`, or `There is also not enough stock of ...` after an overdue or credit
  sentence. The decision comes from the allocated lines.
- **Typed totals untouched.** A typed order total has no products, so it is never held for stock,
  and prices stay on the quantity ordered whether or not a line is short.
- **Contract.** Each entry of `lines` gains `allocatedQuantity` and `shortQuantity` (9 fields in
  all); `GET /api/products` gains `availableQuantity`. Stock is never an error: a valid order for
  more than is available gets a 200 with a hold. The Delphi command line prints the same two
  fields.
- **Screens.** Both screens show the available quantity beside each product's price breaks, and
  the allocated and short quantities per line after Check. Neither screen allocates anything; the
  browser page shows what the API returns.
- **Cases.** `spec/credit-check-cases.json` now defines 76 cases (45 successful checks and 31
  errors). CC-39 to CC-51 gained `allocatedQuantity` (equal to the quantity) and
  `shortQuantity` 0 in a third dated amendment (30 November 2026, recorded in the file's
  `amendments` entry); their decisions, amounts and reason texts are unchanged. CC-67 to CC-76
  are new. A new synthetic product, P006 (commercial ice machine, nothing available), is the
  case of a product that is out of stock.

The rules, cases and API contract are in
[docs/superpowers/specs/2026-11-30-stock-allocation-design.md](docs/superpowers/specs/2026-11-30-stock-allocation-design.md).

## Release 5: partial fulfilment

The clerk can now say, per order, "ship what's in stock". With that on, the goods that are
available ship, the rest is back-ordered, and credit is checked against what ships instead of
the whole order.

- **The clerk's choice, per order.** An optional `allowPartial` on the request, and a "Ship
  what's in stock" checkbox on both screens. Off or absent, every result is exactly release 4's.
  It is allowed only with lines; with a typed total it is `400 INVALID_REQUEST`.
- **What ships and what is back-ordered.** Release 4's allocation decides what ships. Each line's
  `allocatedQuantity` ships and its `shortQuantity` is back-ordered, both priced at the quoted
  price (the break the whole ordered quantity reached), so nothing is re-priced.
- **Credit on what ships.** The shipped value is checked against available credit; the back order
  is not. A shortage alone no longer holds the order while something can ship, and
  `INSUFFICIENT_STOCK` is not added. The clerk text says what ships and what is on back order
  (`Approved: ships $540.00 now, within available credit of $3,000.00. $9.00 on back order.`).
- **Overdue still holds.** An overdue invoice holds a partial order whatever ships (CC-83).
- **Nothing short, or nothing shipping.** If no line is short the order reads as any release 4
  order. If nothing ships there is nothing to part-ship, so it is held for stock as in release 4
  with credit checked against the whole order (CC-82, CC-86).
- **Nothing stored.** Nothing is saved, no back-order record is created and no stock is reserved;
  the check is still a question, not a transaction.
- **Contract.** Every 200 body gains `shipTotalCents` and `backOrderTotalCents` after `lines`
  (18 fields in all), both `null` unless `allowPartial` is true on a lines order. `orderTotalCents`
  stays the whole order's value. The Delphi command line gains an `--allow-partial` switch, valid
  only with `--line`.
- **Screens.** Both screens show `Ships ... · Back order ...` under the available credit when
  partial is on. Neither screen computes either amount; the browser page shows what the API
  returns.
- **Cases.** `spec/credit-check-cases.json` now defines 87 cases (55 successful checks and 32
  errors). CC-01 to CC-75 gained `shipTotalCents` and `backOrderTotalCents`, both `null`, in a
  fourth dated amendment (3 December 2026, recorded in the file's `amendments` entry); their
  decisions, amounts and reason texts are unchanged. CC-77 to CC-87 are new.

The rules, cases and API contract are in
[docs/superpowers/specs/2026-12-03-partial-fulfilment-design.md](docs/superpowers/specs/2026-12-03-partial-fulfilment-design.md).

## Release 6: order amendments

The clerk can now check an amendment: the request carries the order as it was placed beside the
order as it is now. An amendment that only takes things away is approved as it stands; any other
amendment is checked as a fresh order, and the result says how much it adds or takes off.

- **The original order is in the request.** An optional `originalLines` array, in the same shape
  as `lines` and allowed only with `lines` (a typed total has nothing to compare; `null`, `[]` and
  a bad element are `400 INVALID_REQUEST`). The original lines are priced by the release 3 rules,
  combined per product; they are not allocated against stock and do not appear in the result,
  only their total does.
- **A pure reduction is approved as it stands.** The amendment reduces the order when, per
  product and using combined quantities, nothing is more than it was, at least one product is
  less (a dropped line counts), and the amended total is no higher than the original total. A cut
  can only lower what the customer owes, so holding it for an old overdue invoice or for credit
  helps nobody. The decision is approve with the new reason code `AMENDMENT_REDUCES_ORDER` and no
  hold reasons (CC-92, CC-93). The result still reports every other fact a fresh check reports.
- **Anything else is a fresh check.** An addition, a swap to a new product, or no change at all
  gets exactly release 5's result with one last sentence: `The amendment adds $105.00.`, `The
  amendment takes off $54.03.` or `The amendment leaves the total unchanged.` An addition does
  not get round an overdue hold (CC-94).
- **Combined quantities.** How the clerk split a product across lines, in either order, does not
  matter (CC-98).
- **The total condition.** Fewer cartons can cost more when a price break is lost: 48 of P001
  cost $504.00, more than 55 at $495.00. That is an addition in money, so it is a fresh check
  (CC-90, CC-91). This condition is exactly what demo 6 removes.
- **Nothing stored.** Nothing is saved and no original order is looked up. `originalLines` is
  trusted as the clerk supplies it; checking that it was ever accepted needs saved orders, which
  is a later release.
- **Contract.** Every 200 body gains `originalTotalCents` and `amendmentDeltaCents` after
  `backOrderTotalCents` (20 fields in all), both `null` unless `originalLines` was sent. The
  delta is the amended total minus the original total. The Delphi command line gains a repeatable
  `--original-line <productId> <quantity>`, given after the `--line` options and valid only with
  `--line`. An original-line pricing error uses the same codes as a line error.
- **Screens.** Both screens have a "Start amendment" button, which takes the current lines as
  the original order, and "Cancel amendment". After Check they show `Original ... · Change ...`
  under the available credit. Neither screen computes either amount; the browser page shows what
  the API returns.
- **Cases.** `spec/credit-check-cases.json` now defines 102 cases (67 successful checks and 35
  errors). CC-01 to CC-86 gained `originalTotalCents` and `amendmentDeltaCents`, both `null`, in
  a fifth dated amendment (3 December 2026, recorded in the file's `amendments` entry); their
  decisions, amounts and reason texts are unchanged. CC-88 to CC-102 are new.

The rules, cases and API contract are in
[docs/superpowers/specs/2026-12-03-order-amendments-design.md](docs/superpowers/specs/2026-12-03-order-amendments-design.md).

## Release 7: saved orders

The clerk can now save an approved order, read it back by its number and amend it later. It is the
first release that writes anything: each application keeps its orders in its own SQLite file. A
saved order is a record only. It does not count against anyone's credit or stock, because that
would change the meaning of every existing check; it is left for a later release. Release 8 makes
open orders count; see below.

- **Save.** `POST /api/orders` takes the lines form of a credit check (`customerId`, `lines`,
  optional `asOfDate` and `allowPartial`; a typed total or `originalLines` is `400
  INVALID_REQUEST`). The check runs exactly as `POST /api/credit-checks` would. An approved order
  is stored and answered `201 {"orderId": n, "saved": true, "result": ...}`; a held one is not
  stored, takes no number and is answered `200 {"orderId": null, "saved": false, "result": ...}`.
  `result` is the 20-field check body.
- **Read.** `GET /api/orders/{orderId}` answers `{"orderId", "customerId", "orderTotalCents",
  "lines": [{"productId", "quantity"}]}`. The number is 1 to 9 ASCII digits and above 0 (`001` is
  order 1); anything else, or a number not stored, is `404 ORDER_NOT_FOUND`.
- **Amend.** `POST /api/orders/{orderId}/amendments` takes `lines` and optionally `asOfDate` and
  `allowPartial` (a `customerId`, `orderTotal` or `originalLines` is invalid). The stored customer
  and the stored lines, as the original order, go into the release 6 check. An approved amendment
  replaces the lines and the total and is answered `200` with `saved` true; a held one changes
  nothing and is answered `200` with `saved` false. The order keeps its number.
- **What is stored.** The customer, the priced total, and the lines as sent (split lines stay
  split) with whole-number quantities. Order numbers are one more than the highest stored, so
  they depend only on the order of successful saves.
- **Database files and reset.** Both APIs take `--db <path>` and the bare switch `--allow-reset`.
  The defaults are `orders-csharp.db` and `orders-rust.db` next to the customers file, and the
  Delphi form uses `data/orders-delphi.db`; `data/*.db` is git-ignored. With `--allow-reset`,
  `POST /api/test/reset` deletes every order and answers `204`; without it the answer is `404`
  and nothing is deleted. The checker and all scripts use scratch files, never the defaults.
  The schema is the same in all three (`orders` and `order_lines`), and the SQL stays within
  SQLite 3.9, the version Delphi's FireDAC links statically.
- **Delphi command line.** `--db <path>` is accepted by every form and opened only by the new
  ones: `--save <customerId> --line <productId> <quantity> ...`, `--amend <orderId> --line ...`
  and `--order <orderId>`. Each of the three requires `--db` (exit 1 without it). The output is
  the API body; exit 2 is a 400 error, exit 3 is `CUSTOMER_NOT_FOUND` or `ORDER_NOT_FOUND`, and a
  held order is a normal run (exit 0).
- **Screens.** Both screens gain "Save order" (which becomes "Save amendment" while an order is
  loaded) and an order number with "Load order". Loading an order fills in its customer and
  lines and starts an amendment with those lines as the original. The release 6 "Start
  amendment" is unchanged. Release 8 changes what happens after a save (see release 8).
- **Scenarios.** `spec/order-scenarios.json` holds 12 scenarios (OS-01 to OS-12) of save, amend
  and read steps, each starting from an empty database, with the expected answers written down
  before the code. The checker resets an API before each scenario and gives the Delphi command
  line a fresh file. It now prints, for example, `csharp: 102/102 cases, 12/12 scenarios`.
  The 102 cases and the 20-field body are unchanged.

The rules, scenarios and API contract are in
[docs/superpowers/specs/2026-12-04-saved-orders-design.md](docs/superpowers/specs/2026-12-04-saved-orders-design.md).

## Release 8: open orders count, and orders can be cancelled

Release 7's saved orders were records only: C002, with $3,000.00 of credit, could save $3,000.00
of orders again and again, and two orders could each take all 60 cartons of P001. Now saved orders
count. A customer's open orders use up that customer's available credit, and everyone's open
orders hold back the stock they ordered, in every check: a plain credit check, a save and an
amendment. So that orders do not pile up for ever, the clerk can also cancel a saved order.

- **Open orders.** An open order is a saved order that is not cancelled. `availableCreditCents`
  is the credit limit, minus the balance owed, minus the saved totals of the customer's own open
  orders (it can be negative, as before). The stock available for a product is the catalogue
  figure minus that product's quantities on every customer's open orders, never below 0; release
  4's allocation then runs on those figures unchanged. A saved total includes any back order, and
  back-ordered quantities wait for stock too (OS-22). A typed total counts open orders for credit
  only.
- **An amendment does not count against itself.** The order being amended is left out of the
  open orders, so amending order 1 from 55 to 58 cartons of P001 is checked against all 60
  available, not 5 (OS-17). This is exactly what demo 8 removes.
- **Texts.** With no open orders every text is exactly as before. Otherwise "available credit of
  X" gains " (Y on open orders)", as in `Held: order exceeds available credit of $2,790.00
  ($210.00 on open orders) by $10.00.`, and a shortage gains the open quantity, as in `Held: not
  enough stock of P001 (21 ordered, 20 available, 40 on open orders).`, where 20 is the figure
  after open orders. The body keeps its 20 fields, so the 102 cases do not change.
  `GET /api/products` and both screens' product lists keep the catalogue figure.
- **Cancel.** `POST /api/orders/{orderId}/cancellation` with body `{}`. A body that is not an
  empty JSON object is `400 INVALID_REQUEST`, a number that is not valid or not stored is `404
  ORDER_NOT_FOUND`, and an order already cancelled is `409 ORDER_CANCELLED`. Otherwise the answer
  is `200` with the read body, which now carries `cancelled` after `orderTotalCents`. A cancelled
  order keeps its number and lines, still reads back with `200`, stops counting, and cannot be
  amended (`409 ORDER_CANCELLED`) or cancelled again. Numbers are never reused, so cancelling the
  newest order does not free its number (OS-21). Cancellations go in a new `cancelled_orders`
  table, created when a file is opened, so release 7 files keep working.
- **One transaction.** Save, amend and cancel each run in one write transaction, and save and
  amend read the open orders inside it, so two saves cannot each pass the check and together
  exceed the credit or stock. A plain check reads them without a write transaction, in one
  snapshot (one statement in Delphi); since it now reads the order store, a database failure on `POST /api/credit-checks` answers `500
  STORAGE_ERROR`.
- **Content type.** Save, amend and cancel require `Content-Type: application/json`: the text
  before the first `;`, trimmed, in any case; parameters such as `charset` are not read. Otherwise
  they answer `415 UNSUPPORTED_MEDIA_TYPE` and change nothing. This stops a page in another browser tab from changing orders on localhost with a
  simple form post. `POST /api/credit-checks` stores nothing and is unchanged.
- **Delphi command line.** `--cancel <orderId>` requires `--db` (exit 1 without it) and prints the
  read body; exit 3 is `ORDER_NOT_FOUND`, and the new exit 4 is `ORDER_CANCELLED`, also for
  `--amend` of a cancelled order. A plain check with `--db` counts that file's open orders;
  without `--db` it counts none, so the 102 cases run as before.
- **Screens.** Both screens gain "Cancel order", available while a saved order is loaded. It first
  asks `Cancel order {n}? It cannot be undone.` (Yes / No on the form, OK / Cancel on the page);
  declining sends nothing and changes nothing. Confirmed, it shows `Order {n} cancelled.`, ends
  the amendment and leaves the customer and lines on the screen.
  After Save order, and after a saved amendment, the order stays loaded (`Amending order {n} ({N}
  lines)`), so a second click amends it instead of saving a duplicate. Loading a cancelled order
  fills in its customer and lines without starting an amendment and shows `Order {n} is
  cancelled.`; an amend or cancel answered `ORDER_CANCELLED` shows the same text and ends the
  amendment.
- **Decided during the build** (amending the design's screens). *Changed by release 9: Check is no
  longer disabled while a saved order is loaded, it previews the amendment (see release 9
  below); the rest of this paragraph is how release 8 was built.* While a saved order is loaded,
  Check is disabled on both screens: Save amendment is the check for a loaded order (it shows the
  result and saves only when approved). A plain check counts the loaded order as open while the
  amendment leaves it out, so the two could disagree, and the API has no way to leave an order
  out of a plain check. A release 6 "Start amendment" used as a dry run of a change to a saved
  order counts that saved order as open (it is a plain check), so to see an amendment of a saved
  order, load it and use Save amendment, which saves only when approved. On the browser page,
  every input and button is locked while a save, amend, cancel or load request is in flight, as
  the Delphi form blocks during its call, so the answer always applies.
- **Scenarios.** `spec/order-scenarios.json` now holds 22 scenarios. In a dated amendment (4
  December 2026, recorded in the file's `amendments` entry) every read body in OS-01 to OS-12
  gained `"cancelled": false`, and OS-03.2, OS-12.2 and OS-12.3, which run with order 1 ($210.00)
  open, now show $2,790.00 of available credit and the open-orders note (OS-12.2's shortfall
  grows from $10,800.00 to $11,010.00). OS-13 to OS-22 are new, with two new step kinds, a plain
  `check` and a `cancel`. The checker now resets each API before the cases as well as before each
  scenario, maps Delphi exit 4 to `409`, and prints, for example, `csharp: 102/102 cases, 22/22
  scenarios`. The 102 cases and the 20-field body are unchanged.

The rules, scenarios and API contract are in
[docs/superpowers/specs/2026-12-04-open-orders-design.md](docs/superpowers/specs/2026-12-04-open-orders-design.md).

## Release 9: preview an amendment

Since release 8, Check was disabled while a saved order was loaded, so the only way to see what a
change to a saved order would do was Save amendment, which saves at once if the answer is
approve. A clerk on the phone with a customer ("if I bump that order to 140, will it still go
through?") could not ask without risking the save. Now Check previews: it gives the answer Save
amendment would give at that moment, and nothing is saved.

- **Route and answer.** `POST /api/orders/{orderId}/amendment-checks` with an amendment's body
  (`lines`, and optionally `asOfDate` and `allowPartial`). The answer is always `200` with `{
  "orderId": n, "saved": false, "result": {...} }`, approve or hold, and `result` is field for
  field what an amendment with the same request would return in that state. Nothing is written
  under any answer. It is a separate route, not a flag on the amendment, so that a client cannot
  save by forgetting a flag, and so that the 20-field body of `POST /api/credit-checks` and the
  102 cases do not change.
- **Validation order.** The amendment's, exactly: content type (`415 UNSUPPORTED_MEDIA_TYPE`),
  shape (`400 INVALID_REQUEST`), lines priced (`400` with the line errors), then the date (`400
  INVALID_AS_OF_DATE`), then the order (`404 ORDER_NOT_FOUND`), cancelled (`409
  ORDER_CANCELLED`) and the customer, and then the check, with the stored lines priced as the
  original and the order itself left out of the open orders (OS-17's rule). No new error codes.
- **One code path.** Each stack runs preview and amendment through the same routine, with the
  write as the only difference, so the two cannot drift. C# and Rust read the order, its lines
  and the open orders in one read (deferred) transaction and take no write lock; Delphi runs the
  shared routine and always rolls back. A preview never consults the save decision (demo 7's
  line): in C# and Rust `saved` is the write flag and the decision, and a preview's flag is
  false, so it never reaches the write.
- **Delphi command line.** `--amend <orderId> --preview --line <productId> <quantity> ...`, with
  `--db`: the same output and exit codes as `--amend` (0, 2, 3, 4), with `saved` false and
  nothing written. `--preview` without `--amend`, or with `--save`, exits 1 (so does `--amend`
  without `--db`, as before). The parser reads arguments by position, so `--preview` in the
  customer, order-id or order-total position needed its own rule: it would otherwise have been
  read as a customer id or order id and exited 3, or as an order total and exited 2. All of
  these exit 1, and `check-all.ps1` asserts it.
- **Screens.** Check is enabled again while a saved order is loaded, exactly when Save amendment
  is (so a loaded order never falls back to the typed-total check), and previews. It sends what
  Save amendment would send and shows the result as a check does, with the line `Preview of order
  {n}: nothing was saved.` The order stays loaded and the amendment label is unchanged. A preview
  answered `ORDER_CANCELLED` shows `Order {n} is cancelled.`, and one answered `ORDER_NOT_FOUND`
  the release 8 text for a missing order; both end the amendment, as for Save amendment. With no
  saved order loaded Check is the plain credit check, as before. On the browser page every input
  and button is locked while a preview is in flight, as for save, amend, cancel and load. This
  replaces release 8's advice to use Save amendment to see an amendment: load the order, change
  the lines and press Check, and press Save amendment only when the customer says yes. A preview
  holds nothing back: Save amendment checks again.
- **Scenarios.** `spec/order-scenarios.json` now holds 27 scenarios, with a new step kind,
  `preview` (the route above; on Delphi `--amend <orderId> --preview`). OS-23 (a preview answers
  as the amendment would, and changes nothing), OS-24 (a held preview), OS-25 (a preview counts
  the other open orders, not its own), OS-26 (a preview of a cancelled or missing order) and
  OS-27 (a preview holds back nothing) are new; OS-01 to OS-22 and the 102 cases are unchanged,
  and the checker prints, for example, `csharp: 102/102 cases, 27/27 scenarios`. The file's
  `amendments` entry (4 December 2026) records the addition.
- **Demo 9** (Delphi, no port, `./scripts/demo-preview-saves-bug.ps1`): the preview passes `True`
  instead of `False` as the save flag of the shared routine, so an approved preview is committed.
  6 scenario steps are expected to fail, 19 fields in all, and all 102 cases still pass; the
  headline step is OS-27.3 (see Failure demonstrations). The expectation file is
  `spec/demo-preview-saves-expected.json`.
- **Demo 8 re-derived.** The preview shares the amendment's leaving-out of its own order, so under
  demo 8's bug the new previews count their own order too. Its script is unchanged; its
  expectation file (dated amendment, 4 December 2026) is now 58 fields in 15 steps, the release 8
  set of 28 fields in 9 steps plus OS-23.2, OS-23.4, OS-23.5, OS-24.2, OS-25.3 and OS-27.2.

The rules, scenarios and API contract are in
[docs/superpowers/specs/2026-12-04-amendment-preview-design.md](docs/superpowers/specs/2026-12-04-amendment-preview-design.md).

## Release 10: list a customer's saved orders

Since release 7 a clerk can load a saved order, but only by typing its number into "Order number",
and the customer on the phone rarely has it ("the tomatoes order from Tuesday"). Release 10 lists
the selected customer's saved orders, open and cancelled, newest first, each with its date, state,
total and first lines; picking one loads it as typing its number and pressing Load order does.

- **Order date.** A save stores the as-of date its check used: the request's `asOfDate`, or today
  (UTC) when absent, as `YYYY-MM-DD` text in a new nullable `order_date` column. An amendment and
  a cancellation never change it, and an order saved before release 10 has none. The date is not
  part of any check, so credit, stock, overdue and open-order rules are unchanged.
- **Older files.** On open, if the column is missing it is added once, inside a write transaction
  that checks again first (so two programs opening the same file do not both add it); the SQL is
  within what SQLite 3.9 (Delphi's static build) accepts. Opening a release 10 file again changes
  nothing.
- **Route and answer.** `GET /api/customers/{customerId}/orders` answers `200` with an array, or
  `[]` for a customer with no stored orders; an unknown customer is `404 CUSTOMER_NOT_FOUND`.
  Each element is `orderId`, `orderDate` (`null` if none), `cancelled`, `orderTotalCents` and
  `lines` (`productId`, `quantity`), the last three exactly what the saved-order read of that
  order answers. Order: newest date first, orders with no date after every dated one, and on the
  same date (or both undated) the higher order number first. The saved-order read, and every
  other answer, is unchanged. C# and Rust read the list in one read (deferred) transaction;
  Delphi reads it in one SELECT, as its open-orders read does.
- **Delphi command line.** `--orders <customerId>` with `--db` prints the same array and exits 0
  (also for `[]`); an unknown customer exits 3. `--orders` without `--db`, with `--save` after
  it, or with `--save` before it exits 1 (the parser reads by position, so `--orders` needed its own rule
  or `--orders C002` would have been read as a plain check and exited 2), and `check-all.ps1`
  asserts all three.
- **Screens.** A "Saved orders" drop-down under the customer on the Delphi form and the browser
  page. Its first item is the prompt `Pick a saved order`, selected whenever nothing is picked;
  with no orders it reads `No saved orders` and is disabled; on the browser page, if the list
  cannot be fetched, it reads `Saved orders unavailable` and is disabled. An item reads `{n} ·
  {D Mon YYYY or —} · {open or cancelled} · {money} · {P001 × 58, … +k more}`, with the first two
  lines and `+k more` for the rest, for example `2 · 3 Dec 2026 · cancelled · $199.90 · P003 ×
  10`. The date is formatted by a fixed formatter on each screen with English month names, never
  the Windows or browser locale. Picking an item puts its number in Order number and loads the
  order as Load order does, then the drop-down returns to the prompt. The list is fetched again
  when the customer changes, after a save that stored an order, a saved amendment, a cancel, and
  a Load that answered. On the browser page the fetch locks the page like any order request.
- **Decided during the build.** A date is shown as `D Mon YYYY` only when it is exactly `YYYY-MM-DD`
  with month 1 to 12 and day 1 to 31; anything else (an older or hand-edited value) is shown as an
  em dash, the same as no date, rather than guessed at. (A controller ruling during the build, not
  in the design.)
- **Scenarios.** `spec/order-scenarios.json` now holds 30 scenarios, with a new step kind, `list`
  (the route above; on Delphi `--orders <customerId>`). OS-28 (newest date first, not newest
  number), OS-29 (same date: higher number first, cancelled orders stay listed) and OS-30 (a
  customer's list holds only that customer's orders, an empty list, and an unknown customer) are
  new; OS-01 to OS-27 and the 102 cases are unchanged, and the checker prints, for example,
  `csharp: 102/102 cases, 30/30 scenarios`. That an amendment keeps the date, and that the
  orders of an older file are listed with no date, are proven by unit tests in each stack, not by
  scenarios (scenarios start from an empty file, and an amendment step would move demo 8's set).
- **Demo 10** (C#, port 5193, `./scripts/demo-listed-by-number-bug.ps1`): the list is ordered by
  order number alone, newest number first. 1 scenario step is expected to fail (OS-28.4), 10
  fields in all, and all 102 cases still pass; OS-29 and OS-30 are unaffected. The expectation
  file is `spec/demo-listed-by-number-expected.json`.

The rules, scenarios and API contract are in
[docs/superpowers/specs/2026-12-05-saved-orders-list-design.md](docs/superpowers/specs/2026-12-05-saved-orders-list-design.md).

## Release 11: dispatch an order

Since release 8 a saved order counts until it is cancelled, and cancelling is the only way an
order stops counting. A real order ships, and the customer is invoiced. Release 11 lets the clerk
dispatch a saved open order: the goods leave the warehouse for good, and the order's total stops
being "on open orders" and becomes an unpaid invoice, due 30 days after dispatch. From then on the
release 1 and 2 rules treat it like any other invoice: it is part of the balance owed, cleared
payments pay it oldest first, and once it is more than 30 days past due it holds the customer.
An order is now saved, amended, cancelled or dispatched.

- **The invoice.** A dispatched order is added to its customer's invoices as `{ "id": "ORD-{n}"
  (no padding), "amountCents": the order's total, "status": "open", "dueDate": dispatch date + 30
  days }` before the release 1 and 2 rules run, and those rules run on the combined list
  unchanged. Terms are 30 days for every customer, so a dispatched order holds its customer from
  31 days after its due date, 61 days after dispatch (OS-33). Cleared payments pay it oldest
  first with the data file's invoices (OS-34). Release 2's tie-break sorts ids ordinally, so two
  invoices with the same due date order `ORD-12` before `ORD-2`; that only changes which id the
  overdue text names, never an amount.
- **Credit does not move at dispatch.** The total leaves "on open orders" and joins the balance
  owed, so available credit is the same just before and just after (OS-31). Open orders
  (`openOrdersCents`, `openQuantity`) count open orders only, neither cancelled nor dispatched,
  and the "on open orders" texts say so.
- **Stock on hand.** A dispatched order's quantities leave the warehouse for every customer's
  checks: stock available for a product is the catalogue figure minus what has been dispatched
  and minus what is on open orders, never below 0, taken off before release 4's allocation
  (OS-32). The shortage text's "{z} on open orders" note has no dispatched counterpart.
  `GET /api/products` and both screens' product lists keep the catalogue figure.
- **Route.** `POST /api/orders/{orderId}/dispatch` with `Content-Type: application/json` and body
  `{}` or `{ "asOfDate": "YYYY-MM-DD" }`; the dispatch date is `asOfDate`, or the date a save
  defaults to. Validation, in order: `415 UNSUPPORTED_MEDIA_TYPE`; `400 INVALID_REQUEST` (not an
  object, any other field, a non-string `asOfDate`); `400 INVALID_AS_OF_DATE`; `404
  ORDER_NOT_FOUND`; `409 ORDER_CANCELLED`; `409 ORDER_DISPATCHED`; `409
  DISPATCH_BEFORE_ORDER_DATE` (a dispatch date before the order's date; the same date is allowed,
  and an order with no date can be dispatched on any date); `409 NOT_ENOUGH_STOCK` (for any
  product, the order's quantity is more than the catalogue figure minus what has been
  dispatched). Success is `200` with the read body. Dispatch runs in one write transaction that
  reads the order's state and the dispatched quantities inside it.
- **Messages.** `ORDER_DISPATCHED`: `That order is dispatched.`; `DISPATCH_BEFORE_ORDER_DATE`:
  `The dispatch date is before the order date.`; `NOT_ENOUGH_STOCK`: `Not enough stock to
  dispatch order {n}: {p} ({o} ordered, {h} on hand).`, naming the first short product in
  product id order.
- **Whole orders, on stock only.** Only a whole order is dispatched, and only when the stock on
  hand covers it. Other open orders do not block it: they have no priority among themselves
  (release 8), and requiring room for them would refuse an order saved first in full whenever a
  later order holds a back order (OS-37). An order with a back order cannot be dispatched, since
  no stock ever comes in; the clerk cancels it and saves what is in stock (OS-36).
- **A dispatched order is final.** Amend, preview and cancel answer `409 ORDER_DISPATCHED` at the
  point release 8 answers `ORDER_CANCELLED`, and so does a second dispatch (OS-35). Nothing
  un-dispatches an order.
- **Read and list.** The read body and every element of the list gain `"dispatchDate"` right
  after `"cancelled"`: `YYYY-MM-DD`, or `null` (always written, never left out). The read body
  gains no other field. The list's order is unchanged.
- **Customers.** `GET /api/customers` has the same fields, but `balanceOwedCents` now includes
  the customer's dispatched orders, through the same balance-owed code the checks use, read on
  each request in one read transaction that takes no write lock. `pendingPaymentsCents` is
  unchanged. This is what keeps the screens' Owed figure from going stale.
- **Storage.** A new `dispatched_orders` table (`order_id`, `dispatch_date`), created when a file
  is opened (`CREATE TABLE IF NOT EXISTS`, within SQLite 3.9), so release 7 to 10 files keep
  working. An order is cancelled if it is in `cancelled_orders`, dispatched if it is in
  `dispatched_orders`, open otherwise, and never in both. Reset deletes from all four tables.
- **Delphi command line.** `--db <path> [--as-of <date>] --dispatch <orderId>` prints the read
  body and exits 0; 2 for a 400, 3 for `ORDER_NOT_FOUND`, and 4 for any 409 (release 8's exit 4
  was `ORDER_CANCELLED` only; the body names the code). `--dispatch` without `--db`, or with
  `--line`, `--save`, `--amend`, `--cancel`, `--order`, `--orders` or `--allow-partial`, exits 1;
  `check-all.ps1` asserts the first two. A plain check counts dispatched orders only with
  `--db`, as for open orders. `--order` and `--orders` print `dispatchDate`.
- **Screens.** A "Dispatch order" button, enabled while a saved open order is loaded. It first
  asks `Dispatch order {n}? It cannot be undone.` (Yes / No on the form, OK / Cancel on the page)
  and sends nothing on No. It dispatches the stored order on the screen's as-of date, whatever
  lines the clerk has edited since loading it. On success the lines are refilled from the answer,
  so they show exactly what shipped, the screen shows `Order {n} dispatched.`, the amendment
  ends, and the customer stays. An error shows the message and leaves the order loaded, except
  `ORDER_CANCELLED`, `ORDER_DISPATCHED` and `ORDER_NOT_FOUND`, which show `Order {n} is
  cancelled.`, `Order {n} is dispatched.` or `No order {n}.` and end the amendment; an amend, preview or cancel answered `ORDER_DISPATCHED`
  does the same. Loading a dispatched order fills in its customer and lines without starting an
  amendment and shows `Order {n} is dispatched.`; Save order then saves those lines as a new
  order. The Saved orders list's state word is now `open`, `cancelled` or `dispatched`. The
  customer summary's Owed includes dispatched orders: the page takes it from `GET
  /api/customers` and fetches that again after a dispatch (and when the backend is switched); the
  Delphi form works it out from the data file plus its own database through the same units as
  the checks, and recomputes it after a dispatch. Neither screen has a reset control (reset is
  the test-only API route used with `--allow-reset`). Neither screen computes anything
  about a dispatch.
- **Scenarios.** `spec/order-scenarios.json` now holds 39 scenarios, with a new step kind,
  `dispatch` (the route above; on Delphi `--dispatch <orderId>` with the scenario's `--db` and
  `--as-of`). In a dated amendment (5 December 2026, recorded in the file's `amendments` entry)
  every read body and list element in OS-01 to OS-30 gained `"dispatchDate": null`; nothing
  else in them changed. OS-31 (a dispatch moves an order from open orders to the balance owed),
  OS-32 (dispatched stock has left the warehouse), OS-33 (a dispatched order falls overdue 61
  days after dispatch), OS-34 (cleared payments pay a dispatched order, oldest first),
  OS-35 (a dispatched order is final), OS-36 (only a whole order in stock is dispatched),
  OS-37 (open orders do not block a dispatch), OS-38 (the list shows dispatched orders) and
  OS-39 (dispatch errors) are new. The 102 cases and the 20-field body are unchanged, and the
  checker prints, for example, `csharp: 102/102 cases, 39/39 scenarios`. `INVALID_REQUEST` for a
  dispatch body, and `GET /api/customers`' owed figure after a dispatch, are shown by unit and
  API tests, not by scenarios (the Delphi command line has no body to get wrong, and the
  checker has no customers step).
- **Demos 2 and 7 re-derived.** Demo 2's expectation file is now 25 fields in 6 cases (adds
  OS-34.3: under newest-first allocation the cleared $800.00 goes to ORD-1 first, so INV-4001 is
  left $120.00 unpaid and is named); demo 7's is now 52 fields in 14 steps (adds OS-32.3 and
  OS-32.4: OS-32.3's held save is stored under the bug and then counts). Both scripts are
  unchanged; demos 1, 3 to 6 and 8 to 10 keep exactly their expected sets.
- **Demo 11** (Rust, port 5192, `./scripts/demo-dispatched-still-open-bug.ps1`): the shared
  "not dispatched" condition on the open-order figures becomes empty, so a dispatched order
  counts twice, as an invoice and as an open order, and its stock is taken off twice. 6 scenario
  steps are expected to fail, 21 fields in all, and all 102 cases still pass; the headline step
  is OS-31.3 (see Failure demonstrations). The expectation file is
  `spec/demo-dispatched-still-open-expected.json`.

The rules, scenarios and API contract are in
[docs/superpowers/specs/2026-12-05-dispatch-orders-design.md](docs/superpowers/specs/2026-12-05-dispatch-orders-design.md).

## Release 12: saved order history

The Angular order history screen opens on the original synthetic catalogue and customer data.
Choose **Ridgeway Catering (C002)**, open **Order #1**, and check its dispatched status, 20 cartons
of crushed tomatoes, and saved total of **$210.00**. Choose **Copper Kettle Café (C003)** to see the
empty list and clear the order detail.

![Angular order history showing the dispatched order for Ridgeway Catering](docs/screenshots/angular-order-history.png)

### Run the demo

Use the .NET 10 SDK and Node.js 22.12+ or 24. From the checkout root, build Angular and start
the opt-in ASP.NET Core history mode.

```powershell
npm --prefix history-web ci
npm --prefix history-web run build
dotnet run --project csharp/src/WholesaleOrderDesk.Api --no-launch-profile -- --history true --urls http://127.0.0.1:5126
```

Open [Order history](http://127.0.0.1:5126/history/). The API seeds
`WholesaleOrderDeskHistoryDemo` on local SQL Server Express (`.\SQLEXPRESS`) using Windows
authentication. The local login needs permission to create the demo database on first run.
For another local SQL Server instance, set `ConnectionStrings__OrderHistory` to its connection
string and use a dedicated demo database. The database persists between runs.

The two saved-order GET routes reuse the original JSON contracts and integer-cent totals.
The history mode uses EF Core and seeds orders from the expected snapshots in scenario OS-38.
The normal C#, Rust and Delphi workflows continue to use their existing stores.

### Verify the workflow

Keep the history API running for the browser test. The SQL Server integration project creates
isolated scratch databases for its contract checks and removes them afterward. Set
`WOD_HISTORY_TEST_SQL` to use a different local instance for the integration tests.

```powershell
dotnet test csharp/tests/WholesaleOrderDesk.History.SqlServerTests/WholesaleOrderDesk.History.SqlServerTests.csproj
Push-Location history-web
npx playwright install chromium
npm test
Pop-Location
./scripts/check-all.ps1
```

The SQL Server tests compare both read routes with OS-28, OS-29, OS-30 and OS-38 and verify undated
orders and line positions. The Playwright test holds the empty customer's response to check that
both the previous order list and detail clear while the new request is still pending.

The Release 12 local run passed six SQL Server tests, one Chromium Playwright test and
`check-all.ps1`. Delphi, C# and Rust each matched all 102 shared cases and 39 scenarios.
All eleven regression demonstrations produced their expected differences.

## Screenshots

Case CC-25 as defined in the cases file (customer C001, order 3000.00, as of 21 December 2026:
overdue and over the credit limit):

![Delphi desktop app showing a hold with two reasons](docs/screenshots/delphi-overdue.png)

![Browser page (Rust backend) showing the same hold](docs/screenshots/web-overdue.jpg)

These two are from release 2. For release 3, the Delphi form with customer C002 and two P001
lines of 6, which combine to 12 and are priced at $10.50 each (total 126.00, approve):

![Delphi desktop app showing two P001 lines of 6 priced as 12 at $10.50](docs/screenshots/delphi-lines.png)

The browser page (Rust backend) with the same order:

![Browser page (Rust backend) showing the same two lines priced as 12 at $10.50](docs/screenshots/web-lines.jpg)

For release 4, the same screens with customer C002 and two P001 lines of 40 and 21, case CC-69 as
defined in the cases file. Only 60 are available, so the first line is allocated 40 with none
short, the second 20 with 1 short, and the order is held (Alloc/Short 40/0 and 20/1):

![Delphi desktop app showing two P001 lines of 40 and 21 allocated 40/0 and 20/1, held](docs/screenshots/delphi-stock.png)

The browser page with the same order, on the C# backend:

![Browser page (C# backend) showing the same two lines allocated 40/0 and 20/1, held](docs/screenshots/web-stock.jpg)

For release 5, the Delphi form with customer C002, a P006 line of 2 and a P001 line of 60 and
"Ship what's in stock" ticked, the CC-79 order (C002, P006 × 2 and P001 × 60, ship what's in stock). Nothing is available of
P006, so the 60 tomatoes ship ($540.00, within the $3,000.00 credit) and the ice machines are on
back order ($3,600.00); the order is approved:

![Delphi desktop app showing CC-79: ships $540.00, back order $3,600.00, approved](docs/screenshots/delphi-partial.png)

The browser page with the same order, on the C# backend:

![Browser page (C# backend) showing the same order: ships $540.00, back order $3,600.00, approved](docs/screenshots/web-partial.jpg)

For release 6, the Delphi form with customer C002 and an amendment that adds to the order, so the
result shows `Original $210.00 · Change +$105.00`. An addition is not a reduction, so it is a
fresh check. A line cannot be selected and removed when the form is driven by script, so this shot shows an addition:

![Delphi desktop app showing an amendment: Original $210.00, Change +$105.00](docs/screenshots/delphi-amendment.png)

The browser page, on the C# backend, with the CC-92 cut: one P005 line of 2 amended to 1. A fresh
check would hold $5,000.00 against $3,000.00 of credit, but the cut only lowers the order, so it
is approved (`Original $10,000.00 · Change -$5,000.00`):

![Browser page (C# backend) showing a cut: Original $10,000.00, Change -$5,000.00, approved](docs/screenshots/web-amendment.jpg)

For release 7, a saved order on each screen:

![Delphi desktop app showing a saved order](docs/screenshots/delphi-saved-order.png)

![Browser page showing a saved order](docs/screenshots/web-saved-order.jpg)

For release 8, the OS-14 situation on each screen: C002 has order 1 (P003 × 100, $1,999.00)
open, so a new order of P003 × 60 ($1,199.40) is held, with $1,001.00 of credit left (`Held:
order exceeds available credit of $1,001.00 ($1,999.00 on open orders) by $198.40.` and `Not
saved: the order is held.`):

![Delphi desktop app showing an order held because of $1,999.00 on open orders](docs/screenshots/delphi-open-orders.png)

The browser page with the same order, on the C# backend:

![Browser page (C# backend) showing the same order held because of $1,999.00 on open orders](docs/screenshots/web-open-orders.jpg)

For release 9, a preview on each screen. The Delphi form has order 1 (P001 × 55, $495.00) loaded
and a second P001 line of 3 added, so the lines read 55 + 3 = 58 cartons (priced as 58, $9.00
each); Check shows `Preview of order 1: nothing was saved.` and an approval whose text says `The
amendment adds $27.00.`, and the order is still 55 cartons in the store:

![Delphi desktop app showing a preview of order 1 with P001 lines of 55 and 3: nothing was saved, approved](docs/screenshots/delphi-amendment-preview.png)

The browser page, on the C# backend, with order 1 changed from P001 × 55 to 58: `The amendment
adds $27.00.` and `Preview of order 1: nothing was saved.`:

![Browser page (C# backend) showing a preview of order 1, P001 55 to 58: nothing was saved](docs/screenshots/web-amendment-preview.jpg)

For release 10, the saved orders list on each screen. The Delphi form has customer C002 and the
Saved orders drop-down closed, showing its item `2 · 3 Dec 2026 · cancelled · $199.90 · P003 × 10`
(the line grid is empty and no order is loaded). The driver staged this state: it set the item
with `CB_SETCURSEL` and did not load it, which normal use never reaches, because a pick loads the
order and puts the prompt back:

![Delphi desktop app showing the Saved orders drop-down closed on order 2, 3 Dec 2026, cancelled, $199.90, P003 x 10](docs/screenshots/delphi-saved-orders.png)

The browser page, on the C# backend, after picking order 3 from the list: the drop-down is back on
`Pick a saved order` and order 3 is loaded below it (`Amending order 3 (1 line)`, one P001 line of
15, Order number 3):

![Browser page (C# backend) with the Saved orders drop-down back on its prompt and order 3 loaded](docs/screenshots/web-saved-orders.jpg)

For release 11, a dispatch on each screen. The Delphi form has customer C002 and a P001 line of
20, right after Dispatch order was clicked and confirmed on order 1: the message reads `Order 1
dispatched.`, Owed is $210.00 (the order's total, now an invoice), Cancel order and Dispatch
order are greyed, and the Saved orders drop-down is on its prompt. The form driver staged this
state, answering the confirmation through its Yes button; the dialog is not in the picture:

![Delphi desktop app after dispatching order 1: Order 1 dispatched, Owed $210.00, Cancel order and Dispatch order greyed](docs/screenshots/delphi-dispatch.png)

The browser page, on the C# backend, after reloading dispatched order 1 with Load order: `Order 1
is dispatched.`, the one P001 line of 20, Owed $210.00 (taken from `GET /api/customers`), and
Cancel order and Dispatch order both greyed. No dialog or drop-down is open:

![Browser page (C# backend) showing dispatched order 1 loaded: Order 1 is dispatched, Owed $210.00, Cancel order and Dispatch order greyed](docs/screenshots/web-dispatch.jpg)

## Running it locally

```powershell
./scripts/build-delphi.ps1        # dcc32 --no-config; exes to delphi/bin, dcus to delphi/dcu (both git-ignored)
dotnet run --project csharp/src/WholesaleOrderDesk.Api   # :5101, keeps running
cargo run --manifest-path rust/Cargo.toml                # :5102, keeps running
./scripts/check.ps1 -Target all
./scripts/demo-pending-bug.ps1
./scripts/demo-newest-first-bug.ps1
./scripts/demo-break-off-by-one-bug.ps1
./scripts/demo-full-stock-per-line-bug.ps1
./scripts/demo-whole-order-credit-bug.ps1
./scripts/demo-quantities-only-reduction-bug.ps1
./scripts/demo-held-order-saved-bug.ps1
./scripts/demo-own-order-counted-bug.ps1
./scripts/demo-preview-saves-bug.ps1
./scripts/demo-listed-by-number-bug.ps1
./scripts/demo-dispatched-still-open-bug.ps1
```

`dotnet run` and `cargo run` each keep running, so start each in its own terminal and run
`check.ps1` and the demos from a third one. `check.ps1` also runs the order scenarios, which need
an API started with `--allow-reset` and a scratch database, for example
`dotnet run --project csharp/src/WholesaleOrderDesk.Api -- --db $env:TEMP/orders-csharp.db --allow-reset`
(`--db` and `--allow-reset` work the same on the Rust API).

`./scripts/check-all.ps1` does the lot in one go: it runs the checker's own self-test, builds
Delphi, runs the unit tests of all three stacks, starts both APIs, runs the shared cases and
scenarios, and stops the APIs again (also on failure), then runs all eleven failure demonstrations. The APIs run
with a scratch order database in a temporary folder that is removed at the end. It also checks that
the Delphi command line exits 1 for `--allow-partial` or `--original-line` with a typed total, and
for `--save` or `--cancel` without `--db`, and for `--preview` without `--amend`, with `--save`, in the order position of `--amend` or as the order total, and for `--orders` without `--db`,
with `--save` after it, or with `--save` before it, and for `--dispatch` without `--db` and for
`--dispatch` with `--line`. It refuses to start
if port 5101, 5102 or 5192 to 5199 is already in use, so stop any API you started manually first.

To use the browser page, start an API yourself (the `dotnet run` or `cargo run` line above, not
`check-all.ps1`, which stops its APIs when it finishes) and open http://localhost:5101 or
http://localhost:5102.

Requirements: PowerShell 7, RAD Studio 10.2 (Delphi), the .NET 10 SDK and a Rust stable toolchain.

### Building on Windows (Rust)

`rust/Cargo.lock` deliberately pins older versions: tokio 1.44.2, tokio-util 0.7.15, mio 1.0.4,
parking_lot 0.12.3, parking_lot_core 0.9.10 and socket2 0.5.10. On the machine this was developed
on, which builds with the GNU host toolchain (no MSVC), the newer versions pulled in newer
windows-sys / windows-link crates that failed to build (no `dlltool`). Do not run a blanket
`cargo update` there. With the MSVC build tools installed the pins can probably be lifted; that
is untested. CI builds with `--locked`.

Release 7 adds `rusqlite` (0.37.0). On the `windows-gnu` target, the toolchain this machine
builds with, it is declared without features, and `rust/build.rs` links it to `winsqlite3.dll`,
the SQLite that ships in `C:\Windows\System32`: this machine has no working C compiler, so the
`bundled` SQLite cannot be compiled. The script writes an empty `libsqlite3.a` into the build's
output folder, so the library the crate asks for resolves, and passes the DLL's path to the
linker. It needs an x86_64 target (the 32-bit `winsqlite3.dll` uses `__stdcall`) and stops with
a message on any other `windows-gnu` architecture; on every other target it does nothing.

Every other target takes the `bundled` feature, which compiles SQLite from source with the
target's C compiler. On MSVC, the default Windows toolchain, that is the C compiler that comes
with the MSVC build tools, so a Windows machine with those installed builds the crate without
`winsqlite3.dll`; off Windows (CI on `ubuntu-latest`) it is the system's C compiler. The MSVC
build has not been run: this machine has no Windows SDK. `Cargo.lock` is the same for every
target. Delphi needs nothing: FireDAC links its own SQLite 3.9.2.

## Continuous integration

GitHub Actions (push and pull request) runs two jobs on `ubuntu-latest`: C# (xUnit tests, the
checker's own self-test, start the API, run the shared cases and scenarios) and Rust (`cargo test`,
build, start the API, run the shared cases and scenarios). Each API starts with a scratch `--db`
in the runner's temporary folder and `--allow-reset`. The failure demonstrations are not run in
CI. **Delphi is built and checked locally only**, because hosted runners have no Delphi compiler.
CI therefore says nothing about the Delphi implementation.

## Failure demonstrations

Each copies one implementation to a scratch folder, changes one line, runs the shared cases against
the modified API or command-line program, and deletes the copy. By definition (the `spec/demo-*-expected.json` files) a demo
passes only if exactly the expected set of failures occurs and nothing else fails. Each shows the
shared cases detect that one mistake; none shows they detect every possible one.

- **Demo 1, `./scripts/demo-pending-bug.ps1` (C#, port 5199):** the cleared-payments filter counts
  pending payments as cleared. 13 of the 102 cases are expected to fail. The headline case is CC-04
  (C001, order 3000.00): the hold becomes an approve.
- **Demo 2, `./scripts/demo-newest-first-bug.ps1` (Rust, port 5198):** the allocation sort is
  reversed, so cleared payments pay the newest invoice first. 5 cases are expected to fail
  (CC-22, CC-23, CC-24, CC-25, CC-27). The headline case is CC-22: an invoice that is 31 days past
  due but fully paid is wrongly reported as overdue. *Amendment, 5 December 2026 (release 11):*
  the expected set gained OS-34.3, so it is now 25 fields in 6 cases (CC-22, CC-23, CC-24, CC-25,
  CC-27 and OS-34.3). Under the bug the cleared $800.00 pays the dispatched ORD-1 first, so
  INV-4001 is left $120.00 unpaid and is named (`oldest unpaid invoice INV-4001 is 77 days past
  due`); the bug shows on a dispatched order too.
- **Demo 3, `./scripts/demo-break-off-by-one-bug.ps1` (Delphi, no port):** the price-break
  comparison `>=` becomes `>`, so a quantity exactly at a break gets the previous break's price.
  6 cases are expected to fail (CC-41, CC-43, CC-47, CC-48, CC-49, CC-51). The headline case is
  CC-41 (C002, 10 units of P001): the unit price stays at $12.00 instead of $10.50.
- **Demo 4, `./scripts/demo-full-stock-per-line-bug.ps1` (C#, port 5197):** every line is allocated
  from the product's full available quantity instead of what is left, so splitting a product
  across lines gets round the stock hold. 3 cases are expected to fail (CC-69, CC-74, CC-75). The
  headline case is CC-69 (C002, P001 lines of 40 and 21, 60 available): the second line is
  allocated 21 instead of 20 and the hold becomes an approve. *Amendment, 3 December 2026
  (release 5):* the expected set gained CC-84 (split lines, partial), so it is now 4 cases
  (CC-69, CC-74, CC-75, CC-84). Under the bug nothing is short, so partial no longer applies and
  the shipment and back-order amounts and the text differ.
- **Demo 5, `./scripts/demo-whole-order-credit-bug.ps1` (Rust, port 5196):** credit is checked
  against the whole order instead of what ships, so a partial order is held for credit it does
  not yet use. 3 cases are expected to fail (CC-79, CC-81, CC-83). The headline case is CC-79
  (C002, a P006 line of 2 and a P001 line of 60, partial): the shipment of $540.00 fits within
  credit, but the whole order of $4,140.00 does not, so the approve becomes a hold.
- **Demo 6, `./scripts/demo-quantities-only-reduction-bug.ps1` (Delphi, no port):** the "reduces"
  decision drops its total test and looks at quantities only, so fewer cartons always count as a
  cut even when they cost more. 2 cases are expected to fail (CC-90, CC-91). The headline case is
  CC-91 (C002, original P005 × 1 and P002 × 26, amended P005 × 1 and P002 × 24): the amended order
  is $128.00 dearer because 24 of P002 lose the price break that 26 reach, and a fresh check holds
  it for credit, but under the bug it is approved as a reduction.
- **Demo 7, `./scripts/demo-held-order-saved-bug.ps1` (C#, port 5195):** the one line that decides
  whether to store an order (`var saved = result.Decision == "approve";`) becomes `var saved =
  true;`, so a held save or amendment is stored anyway. The check itself still runs first, so
  `result` never differs. 6 scenario steps are expected to fail (OS-02.1, OS-02.2, OS-07.2,
  OS-07.3, OS-12.2, OS-12.3), 13 fields in all, and all 102 cases still pass. The headline step is
  OS-02.1 (C002, P005 × 1, held for credit): it should answer `200` with `saved` false and no
  order number, but answers `201` with order 1. *Amendment, 4 December 2026 (release 8):* a held
  save or amendment stored under the bug now counts as an open order, so later steps of the same
  scenario change too. The expected set is now 12 steps, 41 fields in all: OS-12.3 gains its
  held-for-credit result fields, and OS-14.2, OS-14.3, OS-15.2, OS-15.3, OS-19.2 and OS-19.4 are
  added. OS-12.3's text under the bug carries a negative available credit, but the expected set
  lists failing fields, not values, and that `reasonText` fails whatever the formatting, so the
  demo does not by itself pin how a negative amount is written. *Amendment, 5 December 2026
  (release 11):* OS-32.3's held save is stored under the bug and then counts, so OS-32.4 changes
  as well. The expected set is now 14 steps, 52 fields in all: OS-32.3 and OS-32.4 are added.
- **Demo 8, `./scripts/demo-own-order-counted-bug.ps1` (Rust, port 5194):** the line that leaves
  the amended order out of the open orders (`let excluded = exclude_order_id.unwrap_or(0);`)
  becomes `let excluded = exclude_order_id.map_or(0, |_| 0);`, so every amendment counts its own
  earlier version as open. 9 scenario steps are expected to fail (OS-05.2, OS-06.2, OS-07.2,
  OS-08.2, OS-08.3, OS-17.2, OS-17.3, OS-18.2, OS-18.3), 28 fields in all, and all 102 cases still
  pass. The headline step is OS-17.2 (C002, order 1 of P001 × 55 amended to 58): it should be
  approved and saved, but the 55 cartons of order 1 hold back stock from its own amendment, so it
  is held (`58 ordered, 5 available, 55 on open orders`) and not saved. OS-18.2 is held for credit
  the same way, and OS-05 to OS-08's amendments show less available credit.
  *Amendment, 4 December 2026 (release 9):* the preview route shares the amendment's leaving-out,
  so under the bug the new previews count their own order as well. The expected set is now 15
  steps, 58 fields in all: OS-23.2, OS-23.4, OS-23.5, OS-24.2, OS-25.3 and OS-27.2 are added; the
  headline stays OS-17.2.
- **Demo 9, `./scripts/demo-preview-saves-bug.ps1` (Delphi, no port):** the one line that makes a
  preview run the shared amendment routine (`Result := RunAmendment(Store, Order, Customer,
  Products, Priced, AsOf, AllowPartial, False);`) passes `True` instead of `False`, so an
  approved preview is committed. 6 scenario steps are expected to fail (OS-23.2, OS-23.3, OS-23.4,
  OS-27.2, OS-27.3, OS-27.4), 19 fields in all, and all 102 cases still pass; the held previews
  (OS-24, OS-25) are unaffected. The headline step is OS-27.3 (C002, order 1 of P001 × 40,
  previewed at 60, then a save of P001 × 20): the preview stored the 60, so the save is held for
  stock (`0 available, 60 on open orders`) instead of approved as order 2, and OS-27.4 reads
  order 1 back as 60 cartons, not 40.
- **Demo 10, `./scripts/demo-listed-by-number-bug.ps1` (C#, port 5193):** the one line that orders
  the saved orders list (`" ORDER BY o.order_date IS NULL, o.order_date DESC, o.order_id DESC,
  l.line_no"`) becomes `" ORDER BY o.order_id DESC, l.line_no"`, so the list is newest number
  first and ignores the date. 1 scenario step is expected to fail (OS-28.4), 10 fields in all
  (the order id, date, total and the line's product and quantity of the first two elements), and
  all 102 cases still pass. The headline step is OS-28.4 (three saves of C002 on 1, 3 and 2
  December 2026): the list should read orders 2, 3, 1, but under the bug it reads 3, 2, 1.
  OS-29 (same date) and OS-30 are unaffected.
- **Demo 11, `./scripts/demo-dispatched-still-open-bug.ps1` (Rust, port 5192):** the one line that
  leaves dispatched orders out of the open-order figures (`const NOT_DISPATCHED: &str = " AND
  order_id NOT IN (SELECT order_id FROM dispatched_orders)";`) becomes `const NOT_DISPATCHED: &str
  = "";`. Rust's open-order credit total and open quantities are two SQL statements, and both
  take their "not dispatched" condition from that one constant, so the one line double-counts
  both credit and stock. 6 scenario steps are expected to fail, 21 fields in all, and all 102
  cases still pass. The headline step is OS-31.3 (C002, order 1 of P001 x 20 dispatched, then a
  typed total of 2800.00): the hold should read `Held: order exceeds available credit of
  $2,790.00 by $10.00.`, but the dispatched order counts as an invoice and as an open order, so
  it reads `Held: order exceeds available credit of $2,580.00 ($210.00 on open orders) by
  $220.00.` OS-32's stock is taken off twice (`21 ordered, 0 available, 40 on open orders`), and
  OS-33 and OS-34 show reduced available credit.

## Measured results

Release 11, local, one Windows 10 machine (RAD Studio 10.2, .NET 10 SDK, Rust stable on the GNU
host toolchain), 5 December 2026, one `check-all.ps1` run (exit code 0, 745 s, measured as the
wall-clock time between `Get-Date` taken just before and just after the command, started in a
background job) on commit 66e1c10 (the final-review fix commit; the working tree was clean
except for this measured-results edit):

- the checker's self-test passed
- the Delphi CLI steps (the twelve of release 10, and `--dispatch` without `--db` and `--dispatch`
  with `--line`, the last with a scratch `--db`) passed, each asserting exit code 1 (fourteen
  steps)
- delphi: 102/102 cases, 39/39 scenarios
- csharp: 102/102 cases, 39/39 scenarios
- rust: 102/102 cases, 39/39 scenarios
- unit tests: DUnitX 272 passed, xUnit 483 passed, cargo 131 + 82 passed (two test targets)
- `demo-pending-bug.ps1` printed `csharp: 89/102 cases, 39/39 scenarios` and
  `Demo passed: exactly the expected 13 cases failed`.
- `demo-newest-first-bug.ps1` printed `rust: 97/102 cases, 38/39 scenarios` and
  `Demo passed: exactly the expected 6 cases failed`.
- `demo-break-off-by-one-bug.ps1` printed `delphi: 96/102 cases, 39/39 scenarios` and
  `Demo passed: exactly the expected 6 cases failed`.
- `demo-full-stock-per-line-bug.ps1` printed `csharp: 98/102 cases, 39/39 scenarios` and
  `Demo passed: exactly the expected 4 cases failed`.
- `demo-whole-order-credit-bug.ps1` printed `rust: 99/102 cases, 39/39 scenarios` and
  `Demo passed: exactly the expected 3 cases failed`.
- `demo-quantities-only-reduction-bug.ps1` printed `delphi: 100/102 cases, 39/39 scenarios` and
  `Demo passed: exactly the expected 2 cases failed`.
- `demo-held-order-saved-bug.ps1` printed `csharp: 102/102 cases, 32/39 scenarios` and
  `Demo passed: exactly the expected 14 steps failed`.
- `demo-own-order-counted-bug.ps1` printed `rust: 102/102 cases, 29/39 scenarios` and
  `Demo passed: exactly the expected 15 steps failed`.
- `demo-preview-saves-bug.ps1` printed `delphi: 102/102 cases, 37/39 scenarios` and
  `Demo passed: exactly the expected 6 steps failed`.
- `demo-listed-by-number-bug.ps1` printed `csharp: 102/102 cases, 38/39 scenarios` and
  `Demo passed: exactly the expected 1 steps failed`.
- `demo-dispatched-still-open-bug.ps1` printed `rust: 102/102 cases, 35/39 scenarios` and
  `Demo passed: exactly the expected 6 steps failed`. For OS-31.3 (the typed 2800.00 check of C002
  after order 1 was dispatched) it reported:
  - `availableCreditCents: expected 279000, actual 258000`
  - `shortfallCents: expected 1000, actual 22000`
  - `reasonText` actual: `Held: order exceeds available credit of $2,580.00 ($210.00 on open
    orders) by $220.00.`
- Nothing was left listening on ports 5101, 5102 or 5192 to 5199 afterwards, and no `*.db` file
  appeared in `data/`.

Hosted CI, release 11: GitHub Actions runs 47495073603 (push) and 47495101893 (pull request) on
commit ae2a9b6 and run 47495932014 on its merge to main (commit f402ad4), 5 December 2026, all
passed both jobs on ubuntu-latest; each run printed `csharp: 102/102 cases, 39/39 scenarios`
and `rust: 102/102 cases, 39/39 scenarios`.

Release 10 (history), local, one Windows 10 machine (RAD Studio 10.2, .NET 10 SDK, Rust stable on the GNU
host toolchain), 5 December 2026, one `check-all.ps1` run (exit code 0, 581 s) on commit 032e713
(the key fix commit, on top of the fix commit that makes the drop-down load only on a deliberate pick; only this
measured-results edit was uncommitted at the time):

- the checker's self-test passed
- the Delphi CLI steps (the nine of release 9, and `--orders` without `--db`, `--save` after
  `--orders`, and `--save` before `--orders`, the last two with a scratch `--db`) passed, each
  asserting exit code 1 (twelve steps)
- delphi: 102/102 cases, 30/30 scenarios
- csharp: 102/102 cases, 30/30 scenarios
- rust: 102/102 cases, 30/30 scenarios
- unit tests: DUnitX 253 passed, xUnit 439 passed, cargo 108 + 70 passed (two test targets)
- `demo-pending-bug.ps1` printed `csharp: 89/102 cases, 30/30 scenarios` and
  `Demo passed: exactly the expected 13 cases failed`.
- `demo-newest-first-bug.ps1` printed `rust: 97/102 cases, 30/30 scenarios` and
  `Demo passed: exactly the expected 5 cases failed`.
- `demo-break-off-by-one-bug.ps1` printed `delphi: 96/102 cases, 30/30 scenarios` and
  `Demo passed: exactly the expected 6 cases failed`.
- `demo-full-stock-per-line-bug.ps1` printed `csharp: 98/102 cases, 30/30 scenarios` and
  `Demo passed: exactly the expected 4 cases failed`.
- `demo-whole-order-credit-bug.ps1` printed `rust: 99/102 cases, 30/30 scenarios` and
  `Demo passed: exactly the expected 3 cases failed`.
- `demo-quantities-only-reduction-bug.ps1` printed `delphi: 100/102 cases, 30/30 scenarios` and
  `Demo passed: exactly the expected 2 cases failed`.
- `demo-held-order-saved-bug.ps1` printed `csharp: 102/102 cases, 24/30 scenarios` and
  `Demo passed: exactly the expected 12 steps failed`.
- `demo-own-order-counted-bug.ps1` printed `rust: 102/102 cases, 20/30 scenarios` and
  `Demo passed: exactly the expected 15 steps failed`.
- `demo-preview-saves-bug.ps1` printed `delphi: 102/102 cases, 28/30 scenarios` and
  `Demo passed: exactly the expected 6 steps failed`.
- `demo-listed-by-number-bug.ps1` printed `csharp: 102/102 cases, 29/30 scenarios` and
  `Demo passed: exactly the expected 1 steps failed`. For OS-28.4 (the list of C002 after saves on
  1, 3 and 2 December 2026) it reported ten failing fields, all in the first two elements:
  - `body[0].orderId: expected 2, actual 3` and `body[1].orderId: expected 3, actual 2`
  - `body[0].orderDate: expected "2026-12-03", actual "2026-12-02"` and `body[1].orderDate`
    swapped likewise
  - the total and the line's product and quantity of both elements, also swapped
- Nothing was left listening on ports 5101, 5102 or 5193 to 5199 afterwards, and no `*.db` file
  appeared in `data/`.

Hosted CI, release 10: GitHub Actions runs 47448205446 (push) and 47448247580 (pull request) on
commit e28d54e and run 47469585525 on its merge to main (commit ee294e4), 5 December 2026, all
passed both jobs on ubuntu-latest; each run printed `csharp: 102/102 cases, 30/30 scenarios`
and `rust: 102/102 cases, 30/30 scenarios`.

Release 9 (history), local, one Windows 10 machine (RAD Studio 10.2, .NET 10 SDK, Rust stable on the GNU
host toolchain), 4 December 2026, one `check-all.ps1` run (exit code 0, 499 s) on commit 00827bb
(the fix commit that follows the whole-branch review; the branch head before this README commit,
so only this measured-results edit was uncommitted at the time):

- the checker's self-test passed
- the Delphi CLI steps (`--allow-partial` with a typed total, `--original-line` with a typed
  total, `--original-line` before `--line`, `--save` without `--db`, `--cancel` without `--db`,
  `--preview` without `--amend`, `--save --preview`, `--amend --preview` and `C002 --preview`)
  passed, each asserting exit code 1 (nine steps)
- delphi: 102/102 cases, 27/27 scenarios
- csharp: 102/102 cases, 27/27 scenarios
- rust: 102/102 cases, 27/27 scenarios
- unit tests: DUnitX 237 passed, xUnit 426 passed, cargo 100 + 66 passed (two test targets)
- `demo-pending-bug.ps1` printed `csharp: 89/102 cases, 27/27 scenarios` and
  `Demo passed: exactly the expected 13 cases failed`.
- `demo-newest-first-bug.ps1` printed `rust: 97/102 cases, 27/27 scenarios` and
  `Demo passed: exactly the expected 5 cases failed`.
- `demo-break-off-by-one-bug.ps1` printed `delphi: 96/102 cases, 27/27 scenarios` and
  `Demo passed: exactly the expected 6 cases failed`.
- `demo-full-stock-per-line-bug.ps1` printed `csharp: 98/102 cases, 27/27 scenarios` and
  `Demo passed: exactly the expected 4 cases failed`.
- `demo-whole-order-credit-bug.ps1` printed `rust: 99/102 cases, 27/27 scenarios` and
  `Demo passed: exactly the expected 3 cases failed`.
- `demo-quantities-only-reduction-bug.ps1` printed `delphi: 100/102 cases, 27/27 scenarios` and
  `Demo passed: exactly the expected 2 cases failed`.
- `demo-held-order-saved-bug.ps1` printed `csharp: 102/102 cases, 21/27 scenarios` and
  `Demo passed: exactly the expected 12 steps failed`.
- `demo-own-order-counted-bug.ps1` printed `rust: 102/102 cases, 17/27 scenarios` and
  `Demo passed: exactly the expected 15 steps failed`.
- `demo-preview-saves-bug.ps1` printed `delphi: 102/102 cases, 25/27 scenarios` and
  `Demo passed: exactly the expected 6 steps failed`. For OS-27.3 (the save of P001 x 20 after a
  preview of order 1 at 60) it reported:
  - `status: expected 201, actual 200` and `orderId: expected 2, actual null`
  - `saved: expected true, actual false`
  - `result.decision: expected "approve", actual "hold"`
  - `result.reasonText` actual: `Held: not enough stock of P001 (20 ordered, 0 available, 60 on
    open orders).`
  - `result.lines[0].allocatedQuantity: expected 20, actual 0` and `shortQuantity: expected 0,
    actual 20`
  - `result.availableCreditCents`, `result.reasonCode` and `result.holdReasons`, which also differ
    (ten failing fields in all)
- Nothing was left listening on ports 5101, 5102 or 5194 to 5199 afterwards, and no `*.db` file
  appeared in `data/`.

Hosted CI, release 9: GitHub Actions runs 47419869472 (push) and 47419914505 (pull request) on
commit 6fd2867 and run 47421239367 on its merge to main (commit 7ea3f78), 4 December 2026, all
passed both jobs on ubuntu-latest; the merge run printed `csharp: 102/102 cases, 27/27 scenarios`
and `rust: 102/102 cases, 27/27 scenarios`.

Release 8 (history), local, one Windows 10 machine (RAD Studio 10.2, .NET 10 SDK, Rust stable on the GNU
host toolchain), 4 December 2026, one `check-all.ps1` run (exit code 0, 461 s) on commit 60e9f71
(the branch head before this README commit; the script change that adds the `--cancel` CLI step
and demo 8 was uncommitted at the time):

- the checker's self-test passed
- the Delphi CLI steps (`--allow-partial` with a typed total, `--original-line` with a typed
  total, `--original-line` before `--line`, `--save` without `--db`, and `--cancel` without
  `--db`) passed, each asserting exit code 1
- delphi: 102/102 cases, 22/22 scenarios
- csharp: 102/102 cases, 22/22 scenarios
- rust: 102/102 cases, 22/22 scenarios
- unit tests: DUnitX 230 passed, xUnit 387 passed, cargo 100 + 58 passed (two test targets)
- `demo-pending-bug.ps1` printed `csharp: 89/102 cases, 22/22 scenarios` and
  `Demo passed: exactly the expected 13 cases failed`.
- `demo-newest-first-bug.ps1` printed `rust: 97/102 cases, 22/22 scenarios` and
  `Demo passed: exactly the expected 5 cases failed`.
- `demo-break-off-by-one-bug.ps1` printed `delphi: 96/102 cases, 22/22 scenarios` and
  `Demo passed: exactly the expected 6 cases failed`.
- `demo-full-stock-per-line-bug.ps1` printed `csharp: 98/102 cases, 22/22 scenarios` and
  `Demo passed: exactly the expected 4 cases failed`.
- `demo-whole-order-credit-bug.ps1` printed `rust: 99/102 cases, 22/22 scenarios` and
  `Demo passed: exactly the expected 3 cases failed`.
- `demo-quantities-only-reduction-bug.ps1` printed `delphi: 100/102 cases, 22/22 scenarios` and
  `Demo passed: exactly the expected 2 cases failed`.
- `demo-held-order-saved-bug.ps1` printed `csharp: 102/102 cases, 16/22 scenarios` and
  `Demo passed: exactly the expected 12 steps failed`. For OS-12.3, where the held P004 order of
  OS-12.2 was stored as order 2 and counts, it reported among others:
  - `result.availableCreditCents: expected 279000, actual -1101000`
  - `result.decision: expected "approve", actual "hold"`
  - `result.reasonText` actual: `Held: order exceeds available credit of -$11,010.00 ($14,010.00
    on open orders) by $11,109.95.`
- `demo-own-order-counted-bug.ps1` printed `rust: 102/102 cases, 16/22 scenarios` and
  `Demo passed: exactly the expected 9 steps failed`. For OS-17.2 (order 1 of P001 × 55 amended
  to 58) it reported:
  - `saved: expected true, actual false`
  - `result.decision: expected "approve", actual "hold"`
  - `result.reasonText` actual: `Held: not enough stock of P001 (58 ordered, 5 available, 55 on
    open orders). The amendment adds $27.00.`
  - `result.lines[0].allocatedQuantity: expected 58, actual 5`
  - `result.lines[0].shortQuantity: expected 0, actual 53`
  - `result.availableCreditCents`, `result.reasonCode` and `result.holdReasons`, which also differ
    (eight failing fields in all), and OS-17.3 then read the order back unchanged (55, $495.00)
- Nothing was left listening on ports 5101, 5102 or 5194 to 5199 afterwards, and no `*.db` file
  appeared in `data/`.

Hosted CI, release 8: GitHub Actions runs 47284907571 (push) and 47284938634 (pull request) on
commit d9dd0eb and run 47290273115 on its merge to main (commit 64da680), 4 December 2026, all
passed both jobs on ubuntu-latest; the merge run printed `csharp: 102/102 cases, 22/22 scenarios`
and `rust: 102/102 cases, 22/22 scenarios`.

Release 8 follow-up, local, same machine, 4 December 2026, one `check-all.ps1` run (exit code 0,
468 s) on commit 0b40c67 (with this README change uncommitted), after the endpoint concurrency
tests, the C# media-type rule and Delphi's one-statement open-orders read:

- the checker's self-test and the Delphi CLI steps passed
- delphi, csharp and rust: each 102/102 cases, 22/22 scenarios
- unit tests: DUnitX 233 passed, xUnit 400 passed, cargo 100 + 59 passed
- all eight demos printed `Demo passed` with exactly their expected cases or steps failing (13, 5,
  6, 4, 3 and 2 cases; 12 and 9 steps)

Release 7 (history), local, same machine, 4 December 2026, one `check-all.ps1` run (exit code 0,
410 s) on commit b5345e4 (the branch head before that README commit, with nothing uncommitted).
These are historical numbers, when the scenarios file held 12 scenarios:

- the checker's self-test passed
- the Delphi CLI steps (`--allow-partial` with a typed total, `--original-line` with a typed
  total, `--original-line` before `--line`, and `--save` without `--db`) passed, each asserting
  exit code 1
- delphi: 102/102 cases, 12/12 scenarios
- csharp: 102/102 cases, 12/12 scenarios
- rust: 102/102 cases, 12/12 scenarios
- unit tests: DUnitX 205 passed, xUnit 319 passed, cargo 75 + 49 passed (two test targets)
- `demo-pending-bug.ps1` printed `csharp: 89/102 cases, 12/12 scenarios` and
  `Demo passed: exactly the expected 13 cases failed`.
- `demo-newest-first-bug.ps1` printed `rust: 97/102 cases, 12/12 scenarios` and
  `Demo passed: exactly the expected 5 cases failed`.
- `demo-break-off-by-one-bug.ps1` printed `delphi: 96/102 cases, 12/12 scenarios` and
  `Demo passed: exactly the expected 6 cases failed`.
- `demo-full-stock-per-line-bug.ps1` printed `csharp: 98/102 cases, 12/12 scenarios` and
  `Demo passed: exactly the expected 4 cases failed`.
- `demo-whole-order-credit-bug.ps1` printed `rust: 99/102 cases, 12/12 scenarios` and
  `Demo passed: exactly the expected 3 cases failed`.
- `demo-quantities-only-reduction-bug.ps1` printed `delphi: 100/102 cases, 12/12 scenarios` and
  `Demo passed: exactly the expected 2 cases failed`.
- `demo-held-order-saved-bug.ps1` printed `csharp: 102/102 cases, 9/12 scenarios` and
  `Demo passed: exactly the expected 6 steps failed`. For OS-02.1 (the held save) it reported:
  - `status: expected 200, actual 201`
  - `orderId: expected null, actual 1`
  - `saved: expected false, actual true`
  - and OS-02.2 then found the held order: `status: expected 404, actual 200`
  - the other failed steps were OS-07.2 and OS-07.3 (a held amendment saved) and OS-12.2 and
    OS-12.3 (a held save that took order number 2)
- Nothing was left listening on ports 5101, 5102 or 5195 to 5199 afterwards, and no `*.db` file
  appeared in `data/`.

Hosted CI, release 7: GitHub Actions run 47234207282 on the pull request (commit 9977988) and run
47255496098 on its merge to main (commit cab6367), 4 December 2026, both passed both jobs on
ubuntu-latest; the merge run printed `csharp: 102/102 cases, 12/12 scenarios` and `rust: 102/102
cases, 12/12 scenarios`.

Release 6 (history), local, same machine, 3 December 2026, one `check-all.ps1` run (exit code 0) on commit f48738d (the
branch head before this README commit; the script change that adds the CLI step and demo 6 was
uncommitted at the time). These are historical numbers, from before the scenarios existed:

- the checker's self-test passed
- the Delphi CLI steps (`--allow-partial` with a typed total, `--original-line` with a typed
  total, and `--original-line` before `--line`) passed, each asserting exit code 1 (the third was
  added in the release 6 final-review fix commit; the run above predates it)
- delphi: 102/102 passed
- csharp: 102/102 passed
- rust: 102/102 passed
- unit tests: DUnitX 177 passed, xUnit 268 passed, cargo 65 + 35 passed (two test targets)
- `demo-pending-bug.ps1` printed `csharp: 89/102 passed` and
  `Demo passed: exactly the expected 13 cases failed`.
- `demo-newest-first-bug.ps1` printed `rust: 97/102 passed` and
  `Demo passed: exactly the expected 5 cases failed`.
- `demo-break-off-by-one-bug.ps1` printed `delphi: 96/102 passed` and
  `Demo passed: exactly the expected 6 cases failed`.
- `demo-full-stock-per-line-bug.ps1` printed `csharp: 98/102 passed` and
  `Demo passed: exactly the expected 4 cases failed`.
- `demo-whole-order-credit-bug.ps1` printed `rust: 99/102 passed` and
  `Demo passed: exactly the expected 3 cases failed`.
- `demo-quantities-only-reduction-bug.ps1` printed `delphi: 100/102 passed` and
  `Demo passed: exactly the expected 2 cases failed`. For CC-91 it reported:
  - `decision: expected "hold", actual "approve"`
  - `reasonCode: expected "EXCEEDS_AVAILABLE_CREDIT", actual "AMENDMENT_REDUCES_ORDER"`
  - `shortfallCents: expected 264800, actual 0`
  - `holdReasons: expected ["EXCEEDS_AVAILABLE_CREDIT"], actual []`
  - `reasonText`, which also differs (five failing fields in all)
- Nothing was left listening on ports 5101, 5102 or 5196 to 5199 afterwards.

A later `check-all.ps1` run on the final-review fix commit (exit code 0, with all three CLI
steps) gave the same results: 102/102 for each language, the same unit-test counts and the same
six demo outputs.

Hosted CI, release 6: GitHub Actions run 47192256655 on the pull request (commit 6dfa288) and run
47192854151 on its merge to main (commit 7a7e64b), 3 December 2026, both passed both jobs on
ubuntu-latest; the merge run printed `csharp: 102/102 passed` and `rust: 102/102 passed`.

Release 5 (history), local, same machine, 3 December 2026, one `check-all.ps1` run (exit code 0)
on commit a472cc5 (the branch head before that README commit; the final-review fixes were
uncommitted at the time). These are historical numbers, when the cases file defined 87 cases:

- the checker's self-test passed
- the Delphi CLI step (`--allow-partial` with a typed total) passed, which asserts exit code 1
- delphi: 87/87 passed
- csharp: 87/87 passed
- rust: 87/87 passed
- unit tests: DUnitX 156 passed, xUnit 240 passed, cargo 62 + 29 passed (two test targets)
- `demo-pending-bug.ps1` printed `csharp: 74/87 passed` and
  `Demo passed: exactly the expected 13 cases failed`.
- `demo-newest-first-bug.ps1` printed `rust: 82/87 passed` and
  `Demo passed: exactly the expected 5 cases failed`.
- `demo-break-off-by-one-bug.ps1` printed `delphi: 81/87 passed` and
  `Demo passed: exactly the expected 6 cases failed`.
- `demo-full-stock-per-line-bug.ps1` printed `csharp: 83/87 passed` and
  `Demo passed: exactly the expected 4 cases failed`. For CC-84 (C002, P001 lines of 40 and 21,
  partial) it reported:
  - `shipTotalCents: expected 54000, actual 54900`
  - `backOrderTotalCents: expected 900, actual 0`
  - the second line's allocated and short quantities and `reasonText`, which also differ
- `demo-whole-order-credit-bug.ps1` printed `rust: 84/87 passed` and
  `Demo passed: exactly the expected 3 cases failed`.

There is no hosted CI result for release 5 in this section yet either.

Release 4 (history), local, same machine, 30 November 2026, one `check-all.ps1` run (exit code 0)
on commit 5be5756 (the branch head before that README commit; the script change that adds demo 4
was uncommitted at the time). These are historical numbers, when the cases file defined 76 cases:

- the checker's self-test passed
- delphi: 76/76 passed
- csharp: 76/76 passed
- rust: 76/76 passed
- unit tests: DUnitX 143 passed, xUnit 223 passed, cargo 59 + 26 passed (two test targets)
- `demo-pending-bug.ps1` printed `csharp: 63/76 passed` and
  `Demo passed: exactly the expected 13 cases failed`.
- `demo-newest-first-bug.ps1` printed `rust: 71/76 passed` and
  `Demo passed: exactly the expected 5 cases failed`.
- `demo-break-off-by-one-bug.ps1` printed `delphi: 70/76 passed` and
  `Demo passed: exactly the expected 6 cases failed`.
- `demo-full-stock-per-line-bug.ps1` printed `csharp: 73/76 passed` and
  `Demo passed: exactly the expected 3 cases failed`. For CC-75 (C002, P001 lines of 60 and 5) it
  reported:
  - `decision: expected "hold", actual "approve"`
  - `holdReasons: expected ["INSUFFICIENT_STOCK"], actual []`
  - `lines[1].allocatedQuantity: expected 0, actual 5`
  - `lines[1].shortQuantity: expected 5, actual 0`
  - `reasonCode` and `reasonText`, which also differ (six failing fields in all)
- Nothing was left listening on ports 5101, 5102, 5197, 5198 or 5199 afterwards.

There is no hosted CI result for release 4 in this section yet.

Release 3 (history), local, same machine (RAD Studio 10.2, .NET 10 SDK, Rust stable on the GNU
host toolchain), 30 November 2026, one `check-all.ps1` run (exit code 0) on commit e7bf91e (the
branch head before this README commit; the script change that adds demo 3 was uncommitted at the
time). These are historical numbers, when the cases file defined 66 cases:

- delphi: 66/66 passed
- csharp: 66/66 passed
- rust: 66/66 passed
- unit tests: DUnitX 123 passed, xUnit 198 passed, cargo 52 + 23 passed (two test targets)
- `demo-pending-bug.ps1` printed `csharp: 53/66 passed` and
  `Demo passed: exactly the expected 13 cases failed`.
- `demo-newest-first-bug.ps1` printed `rust: 61/66 passed` and
  `Demo passed: exactly the expected 5 cases failed`.
- `demo-break-off-by-one-bug.ps1` printed `delphi: 60/66 passed` and
  `Demo passed: exactly the expected 6 cases failed`. For CC-41 it reported:
  - `orderTotalCents: expected 10500, actual 12000`
  - `lines[0].unitPriceCents: expected 1050, actual 1200`
  - `lines[0].breakMinQuantity: expected 10, actual 1`
  - `lines[0].lineTotalCents: expected 10500, actual 12000`
- Nothing was left listening on ports 5101, 5102, 5198 or 5199 afterwards.

Release 2, local, one Windows 10 machine (RAD Studio 10.2, .NET 10 SDK, Rust stable on the GNU host
toolchain), 29 November 2026, one `check-all.ps1` run (exit code 0). These are historical
numbers, when the cases file defined 38 cases:

- delphi: 38/38 passed
- csharp: 38/38 passed
- rust: 38/38 passed
- unit tests: DUnitX 77 passed, xUnit 118 passed, cargo 36 + 16 passed (two test targets)
- `demo-pending-bug.ps1` printed `csharp: 25/38 passed` and
  `Demo passed: exactly the expected 13 cases failed`. For CC-04 it reported:
  - `balanceOwedCents: expected 250000, actual 180000`
  - `availableCreditCents: expected 250000, actual 320000`
  - `decision: expected "hold", actual "approve"`
  - `reasonText` actual: `Approved: order is within available credit of $3,200.00.`
- `demo-newest-first-bug.ps1` printed `rust: 33/38 passed` and
  `Demo passed: exactly the expected 5 cases failed`. For CC-22 it reported:
  - `decision: expected "approve", actual "hold"`
  - `overdueCents: expected 0, actual 80000`
  - `oldestOverdueInvoiceId: expected null, actual "INV-1002"`

Hosted CI, release 2: GitHub Actions run 46241201263 on commit 7cac0de (29 November 2026) passed
both jobs on ubuntu-latest, with `csharp: 38/38 passed`, `rust: 38/38 passed` and the checker
self-test passing. That run does not cover Delphi or the two demos, which are local only.
(Release 1's run, 46231835883 on commit a3a623c, showed 21/21 for each.)

Not proven for release 2 (history): Delphi on any machine other than this one (it is not built in CI); the C# and Rust
APIs on macOS; the browser page beyond the single CC-25 hold state captured in one browser; the
demos in CI (they are run locally only).

Not proven for release 3 (history): Delphi was built and run on this machine only, and demo 3 is local
only. The browser page's lines controls were checked by hand only for CC-46 on both backends and
CC-57 on C#; the other cases reach the page only through the API checks. The Delphi form's
read-only toggle, clearing and tab order are code-reviewed, not driven.

Not proven for release 4 (history): Delphi and demos 3 and 4 were run on this machine only (CI runs C# and
Rust). The browser page was checked by hand on both backends for CC-69 and CC-67 and at a 375px
width, and the Delphi form was driven for the CC-69 order (30 November 2026); the other cases reach
the screens only through the API checks.

Not proven for release 5 (history): Delphi and all five demos were run on this machine only (CI runs C#
and Rust). The two screens were checked by hand only for the CC-79 order captured in the release 5
screenshots (the browser page on the C# backend); the other partial cases reach the screens only through the API checks.
On the Delphi form, removing the last line unticking and disabling the checkbox is code-reviewed, not driven, and is left for a hand check.
The Delphi CLI's exit 1 for `--allow-partial` with a typed total is asserted by check-all. The browser page was checked by hand
against both backends: CC-79 ticked, untick, CC-80, removing the last line, and 375px width.

Not proven for release 6 (history): Delphi and all six demos were run on this machine only (CI runs C#
and Rust). The two screens were checked by hand only for the amendments in the release 6
screenshots (the Delphi form with an addition, the browser page on the C# backend with the
CC-92 cut); the other amendment cases reach the screens only through the API checks. On the
Delphi form, removing a line during an amendment is not driven by script, so the Delphi screenshot shows
an addition rather than a cut. The Delphi CLI's exit 1 for `--original-line` with a typed total is
asserted by check-all. `originalLines` is trusted as supplied: nothing checks that it was ever an
accepted order. Hosted CI ran on the release 6 pull request and its merge, and both jobs passed
(see above).

Not proven for release 7 (history): Delphi and all seven demos were run on this machine only (CI
runs C# and Rust). On this machine Rust links Windows' own SQLite (3.43.2) and Delphi its static
SQLite 3.9.2, while CI's Rust build on Linux compiles the bundled SQLite; that build has run only
in CI. The Rust build on the MSVC toolchain, which also compiles the bundled SQLite, has not been
run. The two screens were checked by hand only for the saved orders in the release 7 screenshots;
the other scenarios reach the screens only through the API checks. Hosted CI ran on the release
7 pull request and its merge, and both jobs passed (see above).

Not proven for release 8: Delphi and all eight demos were run on this machine only (CI runs C#
and Rust); hosted CI ran on the release 8 pull request and its merge, and both jobs passed (see
above). The Delphi form, and the browser page in a headless browser against both backends, were
driven by script through saving, amending, cancelling and loading orders; the screenshots show
the OS-14 hold, and the other scenarios reach the screens only through the API checks. That two
saves cannot together exceed the credit is shown by unit tests that run saves at once on one
database file, not by the shared scenarios, which run one step at a time: two through the store
in Delphi, C# and Rust, and eight through the save endpoint in C# and Rust (in Rust each with its
own store, as separate processes would be). Reading the open orders outside the write
transaction fails the endpoint tests; Delphi's test already goes through its save path.

Not proven for release 9: Delphi and all nine demos were run on this machine only (CI runs C#
and Rust); hosted CI ran on the release 9 pull request and its merge, and both jobs passed (see
above). The Delphi form, and the browser page in
a headless browser (Edge) against both backends, were driven by script through the preview; hand
checks of the two screens are still to be done by Dmitry. The screenshots show one preview each,
the 55 to 58 addition of OS-23; the other scenarios reach the screens only through the API checks.

Not proven for release 10: Delphi and all ten demos were run on this machine only (CI runs C# and
Rust); hosted CI ran on the release 10 pull request and its merge, and both jobs passed (see
above). The Delphi form (through window messages) and the
browser page (in headless Edge, against both the C# and the Rust backend, with identical results)
were driven by script through the saved orders list; hand checks of the two screens are still to
be done by Dmitry. A pick loads an order only when it is deliberate: a click on an item or Enter
in the open list, or, on the form, the driver's selection change on the closed control. Keyboard
and mouse-wheel use of the drop-down cannot be driven by the scripted messages the Delphi form
check is allowed to send, so it is left for Dmitry's hand check: on the closed control the
arrow keys (Left and Right too), Home, End and Page keys should open the list instead of moving
the selection, a typed letter or digit should do nothing, the wheel should do nothing, moving
or typing inside the open list should load nothing, and Enter or a click should load exactly
one order. On the page, a headless Edge check (Chrome DevTools Protocol key events)
showed that ArrowUp, ArrowDown, ArrowLeft, ArrowRight, Home, End, PageUp and PageDown, the
characters 2 and a, and Space on the focused closed select leave it on its prompt and make no
`/api/orders/` request (a plain select given ArrowRight, 2 or a moves and fires `change`; given
Space it does not change, it opens its list, so Space is left alone on the page), that a programmatic pick (value set, `change` dispatched) loads, and
that the page stays locked until the latest of two overlapping list requests has answered. It did
not show the native popup itself (a headless browser does not draw it), so the keys inside the
open list are also left for the hand check.
The screenshots show one state each, with the drop-down closed (the Delphi one staged by the
driver, as its caption says); the scenarios OS-28 to OS-30 reach the screens only
through the API checks. That an amendment keeps its order's date, and that an older file's orders
are listed with no date, are shown by unit tests, not by the shared scenarios.

Not proven for release 11: Delphi and all eleven demos were run on this machine only (CI runs C#
and Rust); hosted CI ran on the release 11 pull request and its merge, and both jobs passed (see
above). The screens were driven by script: the Delphi
form through window messages and the browser page by a browser script, through dispatching an order
and loading a dispatched one. Hand checks of the two screens are still to be done by Dmitry. The
screenshots show one state each: the Delphi one is staged by the form driver (it answers the
confirmation through its Yes button), and the page one is a reload of an already dispatched
order; neither shows an open dialog or drop-down. The scenarios OS-31 to OS-39 reach the screens
only through the API checks.

## Later releases

Not part of releases 1 to 12, and out of scope for now: dispatching part of an order (a back
order shipped later), receiving stock, editing customers, invoices or payments, authentication
and deployment.

## Licence

MIT. See [LICENSE](LICENSE).
