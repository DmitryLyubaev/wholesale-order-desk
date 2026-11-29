# Wholesale Order Desk

A personal portfolio project: one small business application, built first in Delphi and then
ported to C# and Rust, with one frozen set of synthetic cases (38 of them) on which all three
show identical answers. Every later feature is added to the same three applications.

## Release 1: customer credit check

A clerk picks a fictional customer, enters a proposed order total, and sees the available credit,
an approve or hold decision, and the reason. Nothing is saved; release 1 only checks credit.

- Delphi 10.2 desktop app (VCL), with the rules in their own unit and a command-line entry point
  over the same rules for automated checks.
- C# (ASP.NET Core minimal API, .NET 10) and Rust (Axum) JSON APIs with an identical contract.
- One plain browser page (`web/`) served by both APIs, with a C# / Rust switch.
- `spec/credit-check-cases.json`: release 1's original cases, CC-01 to CC-21 (13 successful checks
  and 8 error cases), run against all three. The file has since been extended and amended; see
  release 2 below for its current contents.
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
  (15 fields in all). `reasonCode` is the first reason, so release 1 clients keep working.
- **As-of date.** Every check has an `asOfDate` (`YYYY-MM-DD`, real Gregorian date, year 1 to 9999).
  Both screens and the command line (`--as-of`) take it; a malformed date is `INVALID_AS_OF_DATE`.
  If it is omitted, all three implementations use the **UTC** calendar date (the original design
  said local date; Rust's standard library has no local time zone). The screens send the local date
  explicitly, so a clerk does not see the difference. Only the one shared case without a date
  (CC-28) uses the default, and its answer does not depend on the date.
- **Cases.** `spec/credit-check-cases.json` now defines 38 cases (23 successful checks and 15 errors).
  CC-01 to CC-21 were amended on 29 November 2026 to carry `asOfDate` 2026-12-01 and the four new
  fields; their decisions, amounts and reason texts are unchanged. The amendment is recorded in the
  file's `amendments` entry.
- One new synthetic customer (C007); `data/customers.json` invoices gained due dates.

The rules, cases and API contract are in
[docs/superpowers/specs/2026-11-29-overdue-hold-design.md](docs/superpowers/specs/2026-11-29-overdue-hold-design.md).

## Screenshots

Case CC-25 as defined in the cases file (customer C001, order 3000.00, as of 21 December 2026:
overdue and over the credit limit):

![Delphi desktop app showing a hold with two reasons](docs/screenshots/delphi-overdue.png)

![Browser page (Rust backend) showing the same hold](docs/screenshots/web-overdue.jpg)

## Running it locally

```powershell
./scripts/build-delphi.ps1        # dcc32 --no-config; exes to delphi/bin, dcus to delphi/dcu (both git-ignored)
dotnet run --project csharp/src/WholesaleOrderDesk.Api   # :5101, keeps running
cargo run --manifest-path rust/Cargo.toml                # :5102, keeps running
./scripts/check.ps1 -Target all
./scripts/demo-pending-bug.ps1
./scripts/demo-newest-first-bug.ps1
```

`dotnet run` and `cargo run` each keep running, so start each in its own terminal and run
`check.ps1` and the demos from a third one.

`./scripts/check-all.ps1` does the lot in one go: it runs the checker's own self-test, builds
Delphi, runs the unit tests of all three stacks, starts both APIs, runs the shared cases, and
stops the APIs again (also on failure), then runs both failure demonstrations. It refuses to start
if port 5101, 5102, 5198 or 5199 is already in use, so stop any API you started manually first.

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

## Continuous integration

GitHub Actions (push and pull request) runs two jobs on `ubuntu-latest`: C# (xUnit tests, the
checker's own self-test, start the API, run the shared cases) and Rust (`cargo test`, build, start
the API, run the shared cases). The failure demonstrations are not run in CI. **Delphi is built and
checked locally only**, because hosted runners have no Delphi compiler. CI therefore says nothing
about the Delphi implementation.

## Failure demonstrations

Each copies one implementation to a scratch folder, changes one line, runs the shared cases against
the modified API, and deletes the copy. By definition (the `spec/demo-*-expected.json` files) a demo
passes only if exactly the expected set of failures occurs and nothing else fails. Each shows the
shared cases detect that one mistake; neither shows they detect every possible one.

- **Demo 1, `./scripts/demo-pending-bug.ps1` (C#, port 5199):** the cleared-payments filter counts
  pending payments as cleared. 13 of the 38 cases are expected to fail. The headline case is CC-04
  (C001, order 3000.00): the hold becomes an approve.
- **Demo 2, `./scripts/demo-newest-first-bug.ps1` (Rust, port 5198):** the allocation sort is
  reversed, so cleared payments pay the newest invoice first. 5 cases are expected to fail
  (CC-22, CC-23, CC-24, CC-25, CC-27). The headline case is CC-22: an invoice that is 31 days past
  due but fully paid is wrongly reported as overdue.

## Measured results

Local, one Windows 10 machine (RAD Studio 10.2, .NET 10 SDK, Rust stable on the GNU host
toolchain), 29 November 2026, one `check-all.ps1` run (exit code 0):

- delphi: 38/38 passed
- csharp: 38/38 passed
- rust: 38/38 passed
- unit tests: DUnitX 75 passed, xUnit 116 passed, cargo 34 + 16 passed (two test targets)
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

Not proven: Delphi on any machine other than this one (it is not built in CI); the C# and Rust
APIs on macOS; the browser page beyond the single CC-25 hold state captured in one browser; the
two demos in CI (they are run locally only).

## Later releases

Not part of releases 1 or 2, each to be added to the existing apps: quantity
pricing, stock allocation, partial fulfilment and order amendments. Also out of scope for now:
editing customers, invoices or payments, a database, authentication and deployment.
