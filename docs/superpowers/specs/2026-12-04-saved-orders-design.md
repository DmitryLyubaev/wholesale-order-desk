# Release 7: saved orders (design)

Date: 4 December 2026. Status: direction picked by Claude at Dmitry's request ("pick a
direction and go").
Builds on: the release 1–6 designs in this folder, last
`docs/superpowers/specs/2026-12-03-order-amendments-design.md` (release 6). Everything they
specify still holds unless this document amends it.

## Intent

Release 7 is the seventh feature in the same three growing applications (Delphi, C#, Rust),
and the first that writes anything. Until now a credit check was only a question: the clerk
asked, got an answer, and nothing was kept. Now the clerk can save an approved order, read it
back by its number, and amend it later. An amendment is checked by the release 6 rules with
the saved order as the original, and is saved only if it is approved. Nothing else changes:
saved orders are a record, and do not count against credit or stock.

It shows the "add one feature, port it twice, prove parity" pattern a seventh time, now with
state, and adds a seventh failure demonstration, this time against C#.

## Goals

- Save an order: the same request as a lines credit check. It is checked, and saved only when
  approved, under the next order number.
- Read a saved order back by its number.
- Amend a saved order: send the new lines; they are checked against the saved order by the
  release 6 rules, and replace it only when approved.
- One SQLite database file per application, created on first use, in the same schema.
- Shared order scenarios (sequences of steps, each starting from an empty database), with
  expected results written down before code and run against Delphi, C# and Rust.
- A seventh failure demonstration ("a held order is saved anyway"), against C#.

## Non-goals

- Saved orders affecting credit or stock (open orders reducing available credit, reserving
  stock). That would change the meaning of every existing check; it can be a later release
  built on this one.
- Listing or searching orders, deleting or cancelling orders, order status (shipped,
  invoiced), amendment history, timestamps, users.
- Saving typed totals. An order is lines.
- Saving held orders, even marked as held.
- One database shared by the three applications. Each has its own file; the schema is the
  same so any file can be read by any of them, but nothing relies on that.
- Any change to `POST /api/credit-checks`, its 20-field body, or the 102 shared cases.

## Anti-goals

- Any change to the result of any existing request or case. Demos 1 to 6 keep their expected
  failure sets unchanged.
- A held order or a held amendment changing what is stored.
- Order numbers that depend on anything but the order of successful saves in that database
  (no clock, no random ids), so scenarios are repeatable.
- A reset that can be reached without being switched on at start-up.
- The same anti-goals as before: no drifting ports, no workplace material, Gmail identity
  only, repository private until Dmitry approves publication.

## Approaches considered

Dmitry asked Claude to pick the direction.

**What a saved order means** (the main choice):

1. **A record only (picked).** Saving and amending reuse the existing checks unchanged; the
   new work is storage, order numbers, and stateful parity. The release 6 rule that the
   original lines are "trusted as supplied" is now backed by a stored, approved order.
2. Open orders count against credit and reserve stock. Rejected for this release: it changes
   what "available credit" and "available stock" mean for every check and every existing
   case. Better as its own release on top of stored orders.

**Where the data lives:**

1. **One SQLite file per application, same schema (picked).** SQLite needs no server.
   Delphi 10.2 already ships FireDAC's SQLite driver; C# takes `Microsoft.Data.Sqlite`; Rust
   takes `rusqlite` (Windows' own SQLite on this machine, its bundled SQLite elsewhere). Separate
   files keep the C# and Rust runs in `check-all.ps1` (which run side by side) from numbering
   each other's orders.
2. One shared file. Rejected: concurrent runs would interleave order numbers and break the
   scenarios.
3. JSON files. Rejected: the release 1 design deferred a real database to exactly this
   release, and SQLite's transactions make "replace the lines only when approved" simple.

**How parity is proved with state:**

1. **Scenarios that start from an empty database (picked).** Each scenario is a list of
   steps (save, amend, read). The Delphi command line gets a fresh database file per
   scenario; each API gets a reset call before each scenario, available only when the API is
   started with `--allow-reset`.
2. Restarting each API per scenario. Rejected: slow, and the checker would have to manage
   processes.

**Builder's calls, recorded here:**

- New dependencies are allowed in this release only for SQLite: `Microsoft.Data.Sqlite`
  10.0.9 (C#; already in the local NuGet cache) and `rusqlite` `=0.37.0` (Rust; added with a
  targeted lockfile update, never a blanket `cargo update`, keeping the README's existing pins).
  On the `windows-gnu` target (this machine's toolchain) the crate links against
  `winsqlite3.dll`, the SQLite that ships in `C:\Windows\System32` (3.43.2 here): this
  machine has no working C compiler (the GNU toolchain's gcc has no `cc1`; Visual Studio 2026
  has `cl.exe` but no C++ libraries or Windows SDK), so the `bundled` feature cannot be
  compiled. `rust/build.rs`, on `windows-gnu` only, requires `target_arch` `x86_64` (32-bit
  `winsqlite3.dll` is `__stdcall`; any other architecture panics with a message saying so),
  writes an empty `libsqlite3.a` into `OUT_DIR` (so the `-lsqlite3` that `libsqlite3-sys` asks
  for resolves) and passes the DLL's path to the linker (`cargo:rustc-link-arg`), which links
  to it directly. Every other target, the Windows default MSVC toolchain included (and CI on
  `ubuntu-latest`), takes the `bundled` feature, which compiles SQLite with that toolchain's C
  compiler (on MSVC, the C compiler that comes with the MSVC build tools). The split is two
  sections, `[target.'cfg(all(windows, target_env = "gnu"))'.dependencies]` without features
  and `[target.'cfg(not(all(windows, target_env = "gnu")))'.dependencies]` with `bundled`;
  `Cargo.lock` is the same for both. Proved in a throwaway crate: `cargo run` and `cargo test`
  link and report `sqlite_version()` 3.43.2. Delphi uses FireDAC (already installed; `FireDAC.inc` links
  SQLite statically on Win32, so no `sqlite3.dll` is needed; the command line needs
  `FireDAC.ConsoleUI.Wait` and the form `FireDAC.VCLUI.Wait`). Nothing else is added.
- That static SQLite is 3.9.2 (proved with a throwaway `dcc32` console build), so the SQL in
  all three stacks stays within SQLite 3.9: no `RETURNING`, no upsert, no window functions.
- An order is saved only when the check's decision is approve. A held order is answered with
  the full check result and `saved: false`, and takes no order number.
- The saved lines are the lines as sent (split lines stay split), with quantities stored as
  integers. The saved total is the priced `orderTotalCents` at save time.
- An amendment keeps the order number. It is checked with the stored lines as the original
  and the stored customer; `allowPartial` and `asOfDate` come from the amendment request.
- The seventh demonstration runs against C#, continuing the rotation (C#, Rust, Delphi, C#,
  Rust, Delphi, C#).

## Rules

### Database

Each application opens (creating if missing) one SQLite file with this schema:

```sql
CREATE TABLE IF NOT EXISTS orders (
  order_id INTEGER PRIMARY KEY,
  customer_id TEXT NOT NULL,
  order_total_cents INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS order_lines (
  order_id INTEGER NOT NULL REFERENCES orders(order_id),
  line_no INTEGER NOT NULL,
  product_id TEXT NOT NULL,
  quantity INTEGER NOT NULL,
  PRIMARY KEY (order_id, line_no)
);
```

- A new order's number is one more than the highest stored `order_id`, or 1 when there are
  none (SQLite's rowid rule without `AUTOINCREMENT`), so after a reset numbering starts at 1.
- Saving writes the order and its lines in one transaction; amending replaces the lines and
  the total in one transaction. `line_no` is 1-based in request order.
- Write transactions take the write lock when they begin (`BEGIN IMMEDIATE`), so two writers
  queue rather than fail on a lock upgrade: C# with `BeginTransaction(deferred: false)`, Rust
  with an immediate transaction, Delphi with `TxOptions.Isolation := xiSnapshot`, which
  FireDAC 10.2's SQLite driver starts as `BEGIN IMMEDIATE`.
- The Delphi store overrides FireDAC's SQLite defaults, which would hold the file locked for as
  long as the connection is open and skip syncing to disk: `LockingMode=Normal` (another form
  window or the command line can use the same file), `Synchronous=Full` (a committed order
  survives a crash), `SharedCache=False` (each connection locks the file on its own, as
  another process does; FireDAC's static SQLite otherwise shares one cache across the process)
  and `UpdateOptions.LockWait` True (FireDAC applies its 10 s `BusyTimeout` only with it;
  without it a busy file fails at once).
- Reset deletes every row from both tables.

### Save

Request: exactly the lines form of a credit-check request — `customerId`, `lines`, optional
`asOfDate`, optional `allowPartial`. `orderTotal` or `originalLines` is `400
INVALID_REQUEST`.

Validation is the credit check's, in the same order (shape, lines, date, customer), with the
same codes. On success the check runs exactly as `POST /api/credit-checks` would. Then:

- approve: the order is saved; answer `201` with
  `{"orderId": <n>, "saved": true, "result": <the 20-field check body>}`;
- hold: nothing is saved; answer `200` with
  `{"orderId": null, "saved": false, "result": <the 20-field check body>}`.

### Read

`orderId` in the path is 1 to 9 ASCII digits with a value above 0; anything else, or a number
not stored, is `404 ORDER_NOT_FOUND`. Answer `200` with:

```json
{ "orderId": 1, "customerId": "C002", "orderTotalCents": 21000,
  "lines": [ { "productId": "P001", "quantity": 20 } ] }
```

Lines in `line_no` order, two fields each.

### Amend

Request: `lines`, optional `asOfDate`, optional `allowPartial`. `customerId`, `orderTotal`
or `originalLines` is `400 INVALID_REQUEST`.

Validation order: shape, lines (as release 3), date, then the order (`404
ORDER_NOT_FOUND`). The stored customer always exists (customers are read-only). Then the
release 6 amended check runs with the stored lines as the original lines and the stored
customer. Then:

- approve: the stored lines and total are replaced; answer `200` with
  `{"orderId": <n>, "saved": true, "result": <20-field body>}`;
- hold: nothing changes; answer `200` with `{"orderId": <n>, "saved": false, "result": …}`.

If the stored lines can no longer be priced (a stored product has left the catalogue), the
answer is `500 STORAGE_ERROR` and nothing changes; the Delphi command line exits 1 with a
message on stderr (the save/amend layer raises `EStoredOrderUnpriced`).

C# connection pooling keeps SQLite files open on Windows; the C# store opens connections
with pooling off, so tests and demos can delete their files.

**Pinned for demo 7:** in C#, the save decision for both saving and amending is one line, of
the form `var saved = result.Decision == "approve";` (exact text fixed by the plan, then never
changed), occurring exactly once in the C# sources.

### Reset

`POST /api/test/reset` answers `204` after deleting every stored order — only when the API
was started with `--allow-reset`. Without it the answer is `404` with an empty body. (Rust
needs an explicit route for this: its static-file fallback would otherwise answer `405` to a
POST. C# removes `--allow-reset` from the arguments before building the host, because
ASP.NET's command-line configuration has no bare switches and would take the next argument as
its value.)

## API contract changes (C# and Rust, identical)

- New: `POST /api/orders`, `GET /api/orders/{orderId}`, `POST /api/orders/{orderId}/amendments`,
  and (with `--allow-reset`) `POST /api/test/reset`.
- New error code `ORDER_NOT_FOUND` (404).
- New start-up options: `--db <path>` (default `data/orders-csharp.db` and
  `data/orders-rust.db`, resolved as `--data` is) and `--allow-reset`.
- `POST /api/credit-checks`, `GET /api/products`, `GET /api/customers`: unchanged.
- `data/*.db` is git-ignored.

### Delphi command line

`--db <path>` plus three new forms (exact grammar fixed by the plan, within the existing
style):

- save: the lines form of a check with `--save` before the customer id;
- amend: `--amend <orderId>` in place of the customer id, then the `--line` options;
- read: `--order <orderId>` alone.

Output is the same JSON as the API body (without a status). Exit codes as now (0 ok, 1 bad arguments, 2 a 400
error, 3 `CUSTOMER_NOT_FOUND`), and 3 for `ORDER_NOT_FOUND`. A held save or amendment is a
successful run (exit 0, `saved` false). `--save`, `--amend` or `--order` without `--db`, or
with a typed total or `--original-line`, is a bad argument (exit 1).

## Screens

Both screens gain, beside Check:

- **Save order:** enabled while there are lines and no amendment is in progress. It saves
  and shows the result as Check does, plus `Saved as order {n}.` or
  `Not saved: the order is held.`
- **Order number** field and **Load order** button: loads a saved order — selects its
  customer, fills the lines, and starts an amendment with those lines as the original,
  labelled `Amending order {n} ({N} lines)`. An unknown number shows `No order {n}.`, where
  `{n}` is the number's value when the text is a valid order number (`001` shows
  `No order 1.`) and the text as typed otherwise (`abc` shows `No order abc.`); both screens
  show the same text. The browser page refuses an order that refers to a customer or product
  missing from the loaded lists; while those lists have not loaded it shows their load error
  instead.
- While amending a loaded order, **Save order** reads **Save amendment** and is enabled while
  there are lines. It amends and shows the result, plus `Order {n} amended.` or
  `Not saved: the amendment is held.` A saved amendment ends the amendment (the lines stay).
- The release 6 "Start amendment" (an unsaved original) is unchanged; while it is in
  progress the save button is disabled.

The browser page uses the API; the Delphi form uses its own database (`data/orders-delphi.db`
by default) through the same Delphi units as the command line.

## Shared order scenarios (`spec/order-scenarios.json`)

A new file, separate from `spec/credit-check-cases.json` (which does not change). Each
scenario starts from an empty database and runs its steps in order. A step is a `save`,
`amend` (with `orderId`) or `read` (with `orderId`), with an expected `status` and either a
`body` or an `errorCode`, compared exactly as the cases are. Failures are reported per step
as `OS-NN.S` (scenario and 1-based step). The checker:

- branches on whether the step expects a `body` or an `errorCode` (not on the status);
- compares nested objects field by field, reporting paths such as `result.decision` and
  `result.lines[0].allocatedQuantity` (and `lines[0].quantity` for read-back bodies);
- reports a step that expected an error but got a body as `status` and `error.code`, and one
  that expected a body but got an error as `status` and `body`;
- maps a Delphi command-line run to a status: exit 0 is `201` for a save with `saved` true and
  `200` otherwise; exit 2 is `400`; exit 3 is `404`.

All use C002 as of 2026-12-01 unless noted. Check bodies are the full 20 fields, as the
matching credit check would give.

| Scenario | Steps → expected |
|---|---|
| OS-01 save and read back | save P001 "20" → 201, order 1, approve `Approved: order is within available credit of $3,000.00.`; read 1 → 200, C002, 21000, [P001 20] |
| OS-02 a held order is not saved | save P005 "1" → 200, order null, saved false, hold, shortfall 200000, `Held: order exceeds available credit of $3,000.00 by $2,000.00.`; read 1 → 404 ORDER_NOT_FOUND |
| OS-03 numbering, split lines kept | save P001 "20" → 201 order 1; save P001 "12", P001 "8", P003 "5" → 201 order 2 (total 30995); read 2 → 200, 30995, [P001 12, P001 8, P003 5] |
| OS-04 save with partial | save P001 "61", allowPartial → 201 order 1, approve, ship 54000, back order 900, `Approved: ships $540.00 now, within available credit of $3,000.00. $9.00 on back order.`; read 1 → [P001 61], 54900 |
| OS-05 amend a cut | save P001 "30" → 201 order 1; amend 1 with P001 "20" → 200, saved true, `AMENDMENT_REDUCES_ORDER`, original 31500, delta -10500, `Approved: the amendment only reduces the order, from $315.00 to $210.00.`; read 1 → [P001 20], 21000 |
| OS-06 amend an addition | save P001 "20" → 201 order 1; amend 1 with P001 "30" → 200, saved true, approve, `Approved: order is within available credit of $3,000.00. The amendment adds $105.00.`; read 1 → [P001 30], 31500 |
| OS-07 a held amendment changes nothing | save P001 "20" → 201 order 1; amend 1 with P005 "1" → 200, order 1, saved false, hold, shortfall 200000, `Held: order exceeds available credit of $3,000.00 by $2,000.00. The amendment adds $4,790.00.`; read 1 → [P001 20], 21000 |
| OS-08 amend twice | save P001 "30" → 201 order 1; amend 1 with P001 "20" → saved (reduces, from $315.00 to $210.00); amend 1 with P001 "25" → 200, saved true, approve, original 21000, delta 5250, `… The amendment adds $52.50.`; read 1 → [P001 25], 26250 |
| OS-09 unknown orders | read 1 → 404 ORDER_NOT_FOUND; amend 7 with P001 "20" → 404 ORDER_NOT_FOUND |
| OS-10 errors save nothing | save C999 P001 "20" → 404 CUSTOMER_NOT_FOUND; save P999 "1" → 400 UNKNOWN_PRODUCT; save P001 "20" → 201 order 1 |
| OS-11 amendment validation order | save P001 "20" → 201 order 1; amend 1 with P001 "0" → 400 INVALID_QUANTITY; amend 9 with P001 "0" → 400 INVALID_QUANTITY (lines before the order); amend 9 with P001 "20", asOfDate `2026-02-30` → 400 INVALID_AS_OF_DATE (date before the order) |
| OS-12 a held save after a saved one | save P001 "20" → 201 order 1; save P004 "6" → 200, saved false (hold for credit and stock); save P003 "5" → 201 order 2 |

Exact bodies (every field) are written in the file by the plan's first task and checked by a
throwaway script against these rules; amounts follow the release 3–6 rules and catalogue.
OS-12's held save is CC-72's result.

The scenarios use C002 only, no quantity exactly at a break other than the first, no split
short product, and no partial order that changes its credit amount, so demos 1 to 6, which
run the checker against all cases, keep their expected sets once the checker also runs the
scenarios: the scenarios simply pass under those bugs. (The builder check confirms this.)

## Failure demonstrations

### Demos 1 to 6 (existing)

Unchanged, with the same expected failure sets: every scenario passes under each of their
bugs (C002 has no payments or invoices; no scenario quantity sits on a later break; OS-03's
split is well within stock; OS-04's whole order is within credit; every reduction also lowers
the total). Their scripts run `check.ps1`, which now also runs the scenarios, so demos 1, 2, 4
and 5 start their APIs with `--db <scratch folder>/orders.db` and `--allow-reset` (an
explicit `--db`, so the repository's default file is never touched). Demos 3 and 6 need no
change: `check.ps1` gives the Delphi command line a fresh file per scenario. Their
expectation files do not change.

### Demo 7 (new, C#): a held order is saved anyway

`scripts/demo-held-order-saved-bug.ps1` (port 5195) copies the C# sources to a scratch
folder. It changes the pinned save line to `var saved = true;`, and stops unless the original
occurs exactly once. It builds and starts the API from the copy with a fresh database and
`--allow-reset`, runs the checker against it, and passes only if the failures equal
`spec/demo-held-order-saved-expected.json` exactly. It deletes the copy and stops the API in a
`finally`.

Under the bug, every held save or amendment is stored anyway (the check itself runs first,
so `result` never differs). Exactly these 13 fields in 6 steps fail, target `csharp`:

| Step | Fields |
|---|---|
| OS-02.1 (held save) | `status`, `orderId`, `saved` |
| OS-02.2 (read 1 now finds it) | `status`, `error.code` |
| OS-07.2 (held amendment; still 200, same order) | `saved` |
| OS-07.3 (read shows the held lines) | `orderTotalCents`, `lines[0].productId`, `lines[0].quantity` |
| OS-12.2 (held save) | `status`, `orderId`, `saved` |
| OS-12.3 (the next save gets 3, not 2) | `orderId` |

## Checks and scripts

- `check.ps1` runs the scenarios after the cases, for each target:
  - Delphi: a fresh temporary database file per scenario, passed with `--db`.
  - APIs: `POST /api/test/reset` before each scenario; if it answers anything but 204, the
    target fails with a clear message ("start the API with --allow-reset").
  - The summary line per target reports both, e.g. `csharp: 102/102 cases, 12/12 scenarios`.
- Its self-test and fake command line move in the same commit as the scenarios file. The
  self-test's exact summary texts change to the new format. The fake command line keeps its
  state in a small file at the `--db` path, so it can answer scenarios.
- `check-all.ps1` starts both APIs with `--db` (a scratch file each) and `--allow-reset`,
  runs demo 7 after demo 6, and adds port 5195 to its "port must be free" checks. Demos 1, 2,
  4 and 5 start their APIs the same way.
- CI starts both APIs with `--db "$RUNNER_TEMP/orders-<stack>.db"` and `--allow-reset`.

## Build order and done

1. Scenarios and checker: `spec/order-scenarios.json`, demo 7's expectation file,
   `check.ps1`'s scenario runner (reset for APIs, fresh file for Delphi), the self-test and
   fake command line, `.gitignore`. Leaves all three implementations failing the scenarios
   until they catch up; the self-test stays green.
2. Delphi: the order store (FireDAC SQLite), save/amend/read on top of the existing checks,
   the command line forms, JSON output, tests. Demos 3 and 6 pass unchanged.
3. Delphi form: Save order / Save amendment, Order number, Load order.
4. C#: the order store (`Microsoft.Data.Sqlite`), the four endpoints, `--db`,
   `--allow-reset`, tests. Demos 1 and 4 pass unchanged.
5. Demo 7 (C#).
6. Rust: the same (`rusqlite`; `winsqlite3.dll` on windows-gnu, bundled elsewhere). Demos 2 and
   5 pass unchanged.
7. Browser page: the same controls.
8. `check-all.ps1`, CI, README: release 7 scope, dated measured results, all seven demos, new
   screenshots.

Release 7 is done when `check-all.ps1` reports 102/102 cases and 12/12 scenarios for each of
Delphi, C# and Rust on this machine, all seven demos pass with exactly their expected failure
sets, and CI is green for C# and Rust on the same.

## Left to the builder

- Internal structure: where the store lives in each stack and how it is opened, as long as
  the checks themselves are reused unchanged and each demo hook line still occurs once.
- The exact dependency versions, the Delphi command line grammar, and the exact text of the
  pinned C# line (all fixed in the plan, then never changed).
- Whether FireDAC links SQLite statically or uses `sqlite3.dll`, as long as the command line
  and the form run on this machine without extra installation.
- Button placement and styling, keeping the screen texts above.
