# Release 9: preview an amendment — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the clerk see exactly what Save amendment would answer for a loaded saved order, in Delphi, C# and Rust and on both screens, without anything being written.

**Architecture:** Each stack runs the preview through the amendment's own code path with one flag, `write`, false: same validation, same re-load of the stored order, same open-orders read leaving the order out, same check; the write is never reached and `saved` is false. C# and Rust run it in a read (deferred) transaction; Delphi in its write transaction, always rolled back. New route `POST /api/orders/{id}/amendment-checks`; Delphi gets `--amend <id> --preview`.

**Tech Stack:** Delphi 10.2 (FireDAC SQLite, DUnitX), C# .NET 10 minimal API (xUnit, `WebApplicationFactory`), Rust (Axum, rusqlite, tokio tests), plain JS page, PowerShell 7 scripts.

**Spec:** `docs/superpowers/specs/2026-12-04-amendment-preview-design.md` (builds on the release 1–8 designs in the same folder).

## Global Constraints

- Original code and synthetic data only. No workplace details in source, commits, tests, screenshots or demos.
- Commits as `Dmitry Lyubaev <Dmitry.Lyubaev@gmail.com>` (set repo-locally); every message ends with a blank line and `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Do not push.
- No new dependencies. SQL stays within SQLite 3.9. Delphi builds with the RAD Studio 10.2 compiler on this machine via `scripts/build-delphi.ps1`.
- Untouched: `POST /api/credit-checks` (request, 20-field body), the 102 cases, save, amend, cancel, read, and OS-01 to OS-22.
- Route: `POST /api/orders/{orderId}/amendment-checks`. Body: an amendment's (`lines`, optional `asOfDate`, optional `allowPartial`). Validation order: 415 → 400 shape (the amendment's message) → line errors → `INVALID_AS_OF_DATE` → 404 `ORDER_NOT_FOUND` → 409 `ORDER_CANCELLED` → customer → check.
- Answer: `200` with `{ "orderId": n, "saved": false, "result": {…} }` whatever the decision; `result` equals what an amendment with the same request would return in that state.
- A preview never reaches the write, and whether it writes never consults the amendment's save decision (`write && IsSaved(result)`, short-circuit, in that order). C# demo 7's hook line `var saved = result.Decision == "approve";` must stay exactly once and unchanged.
- Each existing demo hook line still occurs exactly once in its stack.
- Screen text after a preview: `Preview of order {n}: nothing was saved.` 404/409 texts and behaviour as for Save amendment (`No order {n}.`, `Order {n} is cancelled.`, the amendment ends).
- Delphi form drivers (screenshots) may send only WM_SETTEXT, WM_GETTEXT, BM_CLICK, CB_SETCURSEL, WM_COMMAND/CBN_SELCHANGE (control ID masked to 16 bits) and WM_CLOSE, and only to their own process.
- Ports: C# 5101, Rust 5102; demos use 5194–5199 (demo 9 is Delphi and uses none).

## Review Focus

1. **A preview while another writer holds the lock** (C#, Rust): a clerk previews while another process is mid-save. Expected: the preview answers at once from a snapshot (it takes no write lock). Pinned in Tasks 4 and 5.
2. **Demo 7's bug reaching the preview** (C#): if the preview consulted `IsSaved`, held previews (OS-24, OS-25) would be stored under demo 7's bug and its set would change. Pinned in Task 4 by running demo 7 unchanged.
3. **A Delphi preview leaving its transaction open** after raising (cancelled or missing order): the next save on that store would join a dead transaction. Pinned in Task 2.
4. **A preview with `allowPartial` and short stock**: the clerk ticks "ship what is in stock". Expected: the preview's `result` equals the amendment's field for field (ship and back-order totals included). Pinned in Tasks 2, 4 and 5.
5. **The page applying a preview answer after the clerk changed something**: expected impossible, because the page is locked while the preview is in flight. Pinned by the browser check in Task 7.

---

### Task 1: Scenarios, checker and demo expectations

**Files:**
- Modify: `spec/order-scenarios.json` (OS-23..OS-27, second `amendments` entry)
- Modify: `scripts/check.ps1` (step `preview`), `scripts/tests/fake-cli.ps1`, `scripts/tests/test-check.ps1`
- Modify: `spec/demo-own-order-counted-expected.json` (re-derived, gains `amendments`)
- Create: `spec/demo-preview-saves-expected.json`

**Interfaces:**
- Produces: step kind `preview` = `{ "action": "preview", "orderId": n, "request": { "lines": [...], "asOfDate": "2026-12-01" }, "expect": { "status": s, "body": {...} } }`; for status 200 the body is exactly `orderId, saved, result` with `saved` false. API: `POST {base}/api/orders/{orderId}/amendment-checks`, `application/json`, body built as for `amend`. Delphi: `--data … --products … --db … [--as-of d] [--allow-partial] --amend <orderId> --preview --line p q …`; exit 0 → 200, 2 → 400, 3 → 404, 4 → 409.

- [ ] **Step 1: Write OS-23..OS-27** exactly as the design's table, every field written out. Reuse bodies where the state and request are identical: OS-23.1 = OS-17.1; OS-23.2's `result` = OS-17.2's `result` (with `saved` false); OS-23.4 = OS-17.2; OS-23.5 = OS-17.3; OS-24.1 = OS-18.1; OS-26.1/.2 = OS-20.1/.2; OS-27.3 = OS-15.3 (order 2). The new bodies (OS-24.2, OS-25.*, OS-27.2) are computed by a throwaway script from `data/*.json` and the release 3–8 rules; it also asserts each preview's `result` equals what the amendment with the same request would return in that state, and is not committed. Add the `amendments` entry: `{ "date": "2026-12-04", "release": 9, "summary": "OS-23..OS-27 added, with the preview step kind. OS-01..OS-22 unchanged." }`.
- [ ] **Step 2: Add `preview` to `test-check.ps1`'s guard first** (27 scenarios; actions include `preview`; a 200 preview body is exactly `orderId,saved,result` with `saved` false; a preview expects 200, 400, 404 or 409) and change the clean-run expectations to `delphi: 102/102 cases, 27/27 scenarios`. Add a scenario mutation `FAKE_PREVIEW_SAVED` (the fake answers a preview with `saved` true) that must report `0/1 scenarios` for OS-23.
- [ ] **Step 3: Run `pwsh -NoProfile -File scripts/tests/test-check.ps1`.** Expected: FAIL (the fake and checker do not know `preview`).
- [ ] **Step 4: Implement** `preview` in `Invoke-CliStep` and `Invoke-ApiStep` in `check.ps1` (Delphi: `--amend <id> --preview` before the lines; a preview's exit 0 is 200), and in `fake-cli.ps1` (`--preview` straight after `--amend <id>` makes the action `preview`; `FAKE_PREVIEW_SAVED` flips `saved`). Update `check.ps1`'s header comment to list the step.
- [ ] **Step 5: Run the self-test.** Expected: `check.ps1 self-test passed`.
- [ ] **Step 6: Write the demo expectations.** `demo-preview-saves-expected.json` (target `delphi`): every field that fails when a preview runs as an amendment (writes an approved amendment and answers `saved` true). By the design: OS-23.2 `saved`; OS-23.3 `orderTotalCents`, `lines[0].quantity`; OS-23.4's amendment from 58 to 58 (`originalTotalCents`, `amendmentDeltaCents`, `reasonText` = `… The amendment leaves the total unchanged.`); OS-27.2 `saved`; OS-27.3 held for stock (`0 available, 60 on open orders`) with every field that changes; OS-27.4 read. Held previews (OS-24, OS-25) and OS-26 do not appear. `demo-own-order-counted-expected.json`: the release 8 set plus every new-scenario field that changes when an amendment or preview counts its own order; add `"amendments": [{ "date": "2026-12-04", "release": 9, "summary": "…" }]` stating the new counts. Both sets come from the same throwaway script, which applies each bug to its rules; record each file's field and step counts in its summary.
- [ ] **Step 7: Commit** `spec/order-scenarios.json scripts/check.ps1 scripts/tests/fake-cli.ps1 scripts/tests/test-check.ps1 spec/demo-own-order-counted-expected.json spec/demo-preview-saves-expected.json` — "Add release 9 scenarios, the preview step and demo expectations".

### Task 2: Delphi preview and command line

**Files:**
- Modify: `delphi/src/SavedOrders.pas`, `delphi/CreditCheckCli.dpr`
- Test: `delphi/tests/SavedOrderTests.pas`

**Interfaces:**
- Consumes: `AmendSavedOrder` (unchanged signature), `TOrderOutcome`, `EStoredOrderCancelled`, `EStoredOrderNotFound`, `EStoredOrderUnpriced`.
- Produces: `function PreviewAmendment(Store: TOrderStore; const Order: TStoredOrder; const Customer: TCustomer; const Products: TArray<TProduct>; const Priced: TPricingResult; const AsOf: TIsoDate; AllowPartial: Boolean): TOrderOutcome;` in the interface of `SavedOrders`. Raises exactly as `AmendSavedOrder`; never writes; `Saved` always False; `OrderId` = `Order.OrderId`.

- [ ] **Step 1: Write the failing tests** in `TOrderStoreTests` (C002, as of 2026-12-01; helpers `OneLine`, `MakeLine` exist):
  - `PreviewAnswersAsTheAmendmentAndWritesNothing`: save P001 ×55; `P := PreviewAmendment(… P001 58 …)`; assert `not P.Saved`, `P.OrderId = 1`, `P.Result.Decision = dcApprove`, `P.Result.ReasonText = 'Approved: order is within available credit of $3,000.00. The amendment adds $27.00.'`; `TryLoadOrder(1)` still 49500 with P001 55; then `A := AmendSavedOrder(… same …)` and assert `A.Saved` and every `TCreditCheckResult` field of `P.Result` equals `A.Result` (decision, reason code and text, totals, available credit, shortfall, amendment delta, each line's allocated and short quantity).
  - `HeldPreviewWritesNothing`: save P003 ×140; preview P003 ×160 → hold, `ShortfallCents = 19840`, text `Held: order exceeds available credit of $3,000.00 by $198.40. The amendment adds $399.80.`; order 1 unchanged.
  - `PreviewWithAllowPartialMatchesTheAmendment`: save P001 ×40; preview P001 ×61 with AllowPartial True, then amend the same; all result fields equal (ship and back-order totals included).
  - `PreviewOfCancelledOrMissingOrderRaisesAndReleasesTheStore`: cancel order 1, preview raises `EStoredOrderCancelled`; preview of order 7 raises `EStoredOrderNotFound`; after each, `SaveOrder('C002', 21000, OneLine('P001', 20))` succeeds (no transaction left open).
- [ ] **Step 2: Build and run** `pwsh -NoProfile -File scripts/build-delphi.ps1` then `delphi/bin/CreditRulesTests.exe`. Expected: compile error (`PreviewAmendment` undeclared).
- [ ] **Step 3: Implement.** In the implementation section, move `AmendSavedOrder`'s body into `function RunAmendment(…same parameters…; Write: Boolean): TOrderOutcome;` with `Result.Saved := Write and (Result.Result.Decision = dcApprove);`, the replace only when `Result.Saved`, then `CommitWrite` when `Write` else `RollbackWrite` (and `RollbackWrite` on any exception, as now). `AmendSavedOrder` calls it with `True`. `PreviewAmendment`'s body is exactly the one pinned line `Result := RunAmendment(Store, Order, Customer, Products, Priced, AsOf, AllowPartial, False);` (demo 9 flips its `False`; it must occur once in `delphi/`). Update the unit's header comment.
- [ ] **Step 4: Command line.** `TCliRequest` gains `Preview: Boolean`. In `TryParseArguments`, after `--amend <orderId>`, an optional `--preview` sets it; `--preview` anywhere else (including the customer position) makes the parse fail (exit 1). In `RunSaved`, the amend branch calls `PreviewAmendment` when `Req.Preview`, else `AmendSavedOrder`; output and exit codes otherwise identical.
- [ ] **Step 5: Build and run the tests.** Expected: all pass (233 + 4). Then `pwsh -NoProfile -File scripts/check.ps1 -Target delphi -CliPath delphi/bin/CreditCheckCli.exe` → `delphi: 102/102 cases, 27/27 scenarios`; demos 3 and 6 (`scripts/demo-break-off-by-one-bug.ps1`, `scripts/demo-quantities-only-reduction-bug.ps1`) pass unchanged.
- [ ] **Step 6: Commit** — "Preview an amendment in Delphi".

### Task 3: Delphi form — Check previews a loaded order

**Files:**
- Modify: `delphi/src/MainForm.pas`
- Create: `docs/screenshots/delphi-amendment-preview.png`

**Interfaces:**
- Consumes: `PreviewAmendment` (Task 2).

- [ ] **Step 1: Button state.** In `UpdateSaveButton`, `btnCheck.Enabled := (FLoadedOrderId = 0) or btnSave.Enabled;` (after `btnSave.Enabled` is set), replacing the release 8 comment with one saying Check previews a loaded order.
- [ ] **Step 2: `btnCheckClick`.** When `FLoadedOrderId > 0`, run the preview instead of exiting: the same inputs as `btnSaveClick`'s amendment branch (price the lines, the selected customer, the as-of date, ship-partial), `PreviewAmendment` with an order holding only `FLoadedOrderId`, the same exception handling (`Order {n} is cancelled.` / `No order {n}.` and `CancelAmendment`; other exceptions the store-error dialog), then `ShowResult` and `lblSaved.Caption := 'Preview of order ' + IntToStr(FLoadedOrderId) + ': nothing was saved.'`. The order stays loaded. Share the input-gathering with `btnSaveClick` rather than copying it.
- [ ] **Step 3: Build and drive the form** (allowed messages only): save C002 P001 ×55, which stays loaded; set the line to 58; Check. Expected: the approve text with `The amendment adds $27.00.`, `Preview of order 1: nothing was saved.`, label still `Amending order 1 (1 line)`; Load order 1 shows 55. Save the window capture as `docs/screenshots/delphi-amendment-preview.png`. Delete the scratch database.
- [ ] **Step 4: Commit** — "Check previews a loaded order on the Delphi form".

### Task 4: C# preview route

**Files:**
- Modify: `csharp/src/WholesaleOrderDesk.Api/OrderEndpoints.cs`, `csharp/src/WholesaleOrderDesk.Api/OrderStore.cs`
- Test: `csharp/tests/WholesaleOrderDesk.Tests/OrderApiTests.cs`

**Interfaces:**
- Produces: `public T InReadTransaction<T>(Func<OrderTransaction, T> work)` on `OrderStore` (a deferred transaction, as `Load` uses). Route `POST /api/orders/{id}/amendment-checks`.

- [ ] **Step 1: Write the failing tests** (helpers: `Save`, `Amend`, `Read`, `PostAs`, `Route`, `AssertError`, `AssertOrder`):
  - Add `"preview"` to `Route` (URL `/api/orders/{id}/amendment-checks`, the amend body) and to `RejectedContentTypes`, `AcceptedContentTypes` (status OK) and `UnsupportedMediaTypeComesBeforeTheOrderNumber`; in `JsonContentTypesAreAccepted`, for `preview` assert order 1 still reads `"quantity":20`.
  - `PreviewAnswersAsTheAmendmentAndWritesNothing`: save P001 55; preview P001 58 → 200, body starts `{"orderId":1,"saved":false,"result":`; read 1 unchanged (49500, 55); amend P001 58 → 200 saved true; the `result` objects of the two answers are byte-identical.
  - `HeldPreviewWritesNothing`: OS-24's numbers and text; read unchanged.
  - `PreviewWithAllowPartialMatchesTheAmendment`: save P001 40; preview then amend P001 61 with `allowPartial` true; `result` byte-identical.
  - `PreviewErrorsFollowTheAmendmentOrder`: invalid shapes (`customerId`, `orderTotal`, `originalLines` present; no `lines`) → 400 with the amendment's message; `abc`, `0`, `9` → 404; cancelled → 409; quantity `"0"` on a cancelled order → 400 `INVALID_QUANTITY`.
  - `PreviewTakesNoWriteLock`: save an order; open a `SqliteConnection` on `factory.DbPath`, run `BEGIN IMMEDIATE`; preview → 200 within 2 seconds; roll the connection back.
- [ ] **Step 2: Run** `dotnet test csharp/tests/WholesaleOrderDesk.Tests --filter "FullyQualifiedName~Preview|FullyQualifiedName~ContentType"`. Expected: the new tests fail (404 from the unknown route).
- [ ] **Step 3: Implement.** Move the amendment route's body into one private handler taking `bool write`, used by both routes; inside the transaction use `var saved = write && IsSaved(result);` and replace only when `saved`. `write` true runs in `store.InWriteTransaction`, false in `store.InReadTransaction`. `IsSaved` and its hook line are unchanged.
- [ ] **Step 4: Run** the full suite (`dotnet test csharp/tests/WholesaleOrderDesk.Tests`). Expected: all pass. Then `pwsh -NoProfile -File scripts/check.ps1 -Target csharp` against a running API (`dotnet run --project csharp/src/WholesaleOrderDesk.Api -- --urls http://localhost:5101 --db <scratch> --allow-reset`) → `csharp: 102/102 cases, 27/27 scenarios`; demos 1, 4 and 7 (`demo-pending-bug.ps1`, `demo-full-stock-per-line-bug.ps1`, `demo-held-order-saved-bug.ps1`) pass with their unchanged sets.
- [ ] **Step 5: Commit** — "Add the amendment preview route in C#".

### Task 5: Rust preview route

**Files:**
- Modify: `rust/src/api.rs`, `rust/src/orders.rs`
- Test: `rust/tests/api.rs`

**Interfaces:**
- Produces: `pub fn in_read_transaction<T>(&self, work: impl FnOnce(&OrderTransaction<'_>) -> rusqlite::Result<T>) -> rusqlite::Result<T>` on `OrderStore` (deferred). Route `/api/orders/{id}/amendment-checks`.

- [ ] **Step 1: Write the failing tests**, the same five as Task 4 (names in snake_case), using `Orders`, `write_route` (gains `"preview"`), `post_as`, `assert_error`, `assert_order`. `preview_takes_no_write_lock` opens an `OrderStore` on a temp file, saves through a router on it, holds `BEGIN IMMEDIATE` on a separate `rusqlite::Connection`, and asserts the preview answers 200 within 2 seconds (`tokio::time::timeout`).
- [ ] **Step 2: Run** `cargo test --test api -- preview content_types` in `rust/`. Expected: the new tests fail.
- [ ] **Step 3: Implement.** `amend_order` and a new `preview_amendment` handler both call one `fn amend_or_preview(state: &AppState, order_id: Result<Path<String>, PathRejection>, headers: &HeaderMap, body: &Bytes, write: bool) -> Response`; inside, `let saved = write && result.decision == "approve";`, replace only when `saved`, and the closure runs in `in_write_transaction` when `write`, else `in_read_transaction`. Register the route next to `/amendments`. The demo 8 hook line in `orders.rs` is unchanged.
- [ ] **Step 4: Run** `cargo test` in `rust/`. Expected: all pass. Then the checker against the Rust API on 5102 → `rust: 102/102 cases, 27/27 scenarios`; demos 2 and 5 pass unchanged; demo 8 (`demo-own-order-counted-bug.ps1`) passes with its re-derived set.
- [ ] **Step 5: Commit** — "Add the amendment preview route in Rust".

### Task 6: Demo 9 (Delphi) — a preview saves the amendment

**Files:**
- Create: `scripts/demo-preview-saves-bug.ps1`

**Interfaces:**
- Consumes: the pinned line from Task 2 and `spec/demo-preview-saves-expected.json` from Task 1.

- [ ] **Step 1: Write the script** on the pattern of `scripts/demo-quantities-only-reduction-bug.ps1`: copy `delphi/` (without `bin`, `dcu`) to a scratch folder; in `src/SavedOrders.pas` require exactly one occurrence of `Result := RunAmendment(Store, Order, Customer, Products, Priced, AsOf, AllowPartial, False);` and replace it with the same line ending `True);`; build the CLI there with `build-delphi.ps1 -Project cli -Root <scratch>`; run `check.ps1 -Target delphi -CliPath <copy exe> -ResultJson <file>`; print the OS-27.3 failures first as the headline; pass (exit 0, `Demo passed: exactly the expected N steps failed`) only if the failures equal the expectation file exactly; remove the scratch folder and result file in `finally`.
- [ ] **Step 2: Run it.** Expected: `Demo passed: exactly the expected N steps failed`, N as recorded in the expectation file; the repository is unchanged (`git status` clean apart from the script).
- [ ] **Step 3: Commit** — "Add demo 9: a preview saves the amendment".

### Task 7: Browser page — Check previews a loaded order

**Files:**
- Modify: `web/app.js`
- Create: `docs/screenshots/web-amendment-preview.jpg`

**Interfaces:**
- Produces: exported helper `previewMessage(orderId)` → `"Preview of order " + orderId + ": nothing was saved."`, listed with the other exports.

- [ ] **Step 1: Button state.** In `updateButtons`, set `els.save.disabled` first, then `els.check.disabled = busy || customers.length === 0 || (loadedOrderId > 0 && els.save.disabled);`, and replace the release 8 comment.
- [ ] **Step 2: `runCheck`.** When `loadedOrderId > 0`, call a new `runPreview()` instead of returning. `runPreview` sends exactly `runSave`'s amendment payload to `/api/orders/{id}/amendment-checks` under `blockPage(true)`; on a 200 with a boolean `saved` and a `result` it calls `showResult` and `showSaved(previewMessage(orderId))` and leaves the order loaded; on 404/409 it shows `orderGoneMessage(...)` and calls `cancelAmendment()`; otherwise `showError(errorText(...))`; unreachable → `notReachable`. Share the payload-building with `runSave`.
- [ ] **Step 3: Check in the browser** against both backends (C# 5101 and Rust 5102, scratch databases): save C002 P001 ×55; change to 58; Check → approve text with `The amendment adds $27.00.` and `Preview of order 1: nothing was saved.`; Load order 1 shows 55; Save amendment then amends. While the preview request is in flight, every input and button is disabled. Save the C# capture as `docs/screenshots/web-amendment-preview.jpg`.
- [ ] **Step 4: Commit** — "Check previews a loaded order on the browser page".

### Task 8: check-all, README, measured run

**Files:**
- Modify: `scripts/check-all.ps1`, `README.md`

- [ ] **Step 1: `check-all.ps1`.** Run `demo-preview-saves-bug.ps1` after demo 8; add the step `Delphi CLI rejects --preview without --amend` (`--data … --products … --db <scratch> --preview --line P001 1` must exit 1); update the header comment.
- [ ] **Step 2: README.** A release 9 section (the route and answer, the validation order, Delphi `--amend … --preview`, the screens, OS-23..OS-27, demo 9, demo 8 re-derived), the release 8 "Decided during the build" Check text marked as changed by release 9, the opening paragraph's scenario count (27 as of release 9), "Later releases" without the preview, the two screenshots, and a "Not proven for release 9" paragraph (Delphi and demos on this machine only; screens checked by hand for the OS-23 preview).
- [ ] **Step 3: Run** `pwsh -NoProfile -File scripts/check-all.ps1` (about 8 minutes). Expected: exit 0; `delphi`, `csharp` and `rust` each `102/102 cases, 27/27 scenarios`; all nine demos `Demo passed`. Record the measured results (commit, seconds, unit-test counts, each demo's line) in the README's "Measured results" as release 8's are.
- [ ] **Step 4: Commit** — "Run demo 9 in check-all and document release 9".
