# Wholesale Order Desk

A personal portfolio project: one small business application, built first in Delphi and then
ported to C# and Rust, with one frozen set of synthetic cases (21 of them) on which all three
show identical answers. Every later feature is added to the same three applications.

## Release 1: customer credit check

A clerk picks a fictional customer, enters a proposed order total, and sees the available credit,
an approve or hold decision, and the reason. Nothing is saved; release 1 only checks credit.

- Delphi 10.2 desktop app (VCL), with the rules in their own unit and a command-line entry point
  over the same rules for automated checks.
- C# (ASP.NET Core minimal API, .NET 10) and Rust (Axum) JSON APIs with an identical contract.
- One plain browser page (`web/`) served by both APIs, with a C# / Rust switch.
- `spec/credit-check-cases.json`: 21 frozen cases, defined in that file (13 successful checks and
  8 error cases), run against all three.
- All money is whole cents in 64-bit integers. All data (`data/customers.json`) is synthetic.

The rules, cases and API contract are in
[docs/superpowers/specs/2026-11-29-credit-check-design.md](docs/superpowers/specs/2026-11-29-credit-check-design.md).

## Screenshots

Case CC-03 as defined in the cases file (customer C001, order 2500.01):

![Delphi desktop app showing a hold](docs/screenshots/delphi-hold.png)

![Browser page showing the same hold](docs/screenshots/web-hold.jpg)

## Running it locally

```powershell
./scripts/build-delphi.ps1        # dcc32 --no-config; exes to delphi/bin, dcus to delphi/dcu (both git-ignored)
dotnet run --project csharp/src/WholesaleOrderDesk.Api   # :5101, keeps running
cargo run --manifest-path rust/Cargo.toml                # :5102, keeps running
./scripts/check.ps1 -Target all
./scripts/demo-pending-bug.ps1
```

`dotnet run` and `cargo run` each keep running, so start each in its own terminal and run
`check.ps1` and the demo from a third one.

`./scripts/check-all.ps1` does the lot in one go: it runs the checker's own self-test, builds
Delphi, runs the unit tests of all three stacks, starts both APIs, runs the shared cases, and
stops the APIs again (also on failure). It refuses to start if port 5101 or 5102 is already in
use, so stop any API you started manually first.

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
checker's own self-test, start the API, run the shared cases) and Rust (`cargo test`, build, start the API, run the shared
cases). **Delphi is built and checked locally only**, because hosted runners have no Delphi
compiler. CI therefore says nothing about the Delphi implementation.

## Failure demonstration

`./scripts/demo-pending-bug.ps1` copies the C# solution to a scratch folder, changes the one
line that filters cleared payments so that pending payments count as cleared, runs the shared
cases against the modified API, and deletes the copy. By definition
(`spec/demo-pending-bug-expected.json`) it passes only if exactly the expected set of failures
occurs and nothing else fails. The headline case is CC-04 (C001, order 3000.00). This shows the
shared cases detect this one mistake; it does not show they detect every possible one.

## Measured results

Local, one Windows 10 machine (RAD Studio 10.2, .NET 10 SDK, Rust stable on the GNU host
toolchain), 29 November 2026, `check-all.ps1` then the demo:

- delphi: 21/21 passed
- csharp: 21/21 passed
- rust: 21/21 passed
- `check-all.ps1` exit code 0; unit tests: DUnitX 39 passed, xUnit 54 passed, cargo 14 + 10 passed
- `demo-pending-bug.ps1` printed `csharp: 13/21 passed` and
  `Demo passed: exactly the expected 8 cases failed`. For CC-04 it reported:
  - `balanceOwedCents: expected 250000, actual 180000`
  - `availableCreditCents: expected 250000, actual 320000`
  - `decision: expected "hold", actual "approve"`
  - `reasonText` actual: `Approved: order is within available credit of $3,200.00.`

Hosted CI: GitHub Actions run 46231835883 on commit a3a623c, 29 November 2026, both jobs passed
on ubuntu-latest; the logs show `csharp: 21/21 passed` and `rust: 21/21 passed`.

Not proven: Delphi on any machine other than this one (it is not built in CI); the C# and Rust
APIs on macOS; the browser page beyond the single CC-03 hold state captured in one browser.

## Later releases

Not part of release 1, each to be added to the existing apps: an overdue-invoice rule, quantity
pricing, stock allocation, partial fulfilment and order amendments. Also out of scope for now:
editing customers, invoices or payments, a database, authentication and deployment.
