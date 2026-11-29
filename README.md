# Wholesale Order Desk

A personal portfolio project: one small business application, built first in Delphi and then
ported to C# and Rust, with one frozen set of synthetic cases proving that all three behave the
same. Every later feature is added to the same three applications.

## Release 1: customer credit check

A clerk picks a fictional customer, enters a proposed order total, and sees the available credit,
an approve or hold decision, and the reason. Nothing is saved; release 1 only checks credit.

- Delphi 10.2 desktop app (VCL), with the rules in their own unit and a command-line entry point
  over the same rules for automated checks.
- C# (ASP.NET Core minimal API, .NET 10) and Rust (Axum) JSON APIs with an identical contract.
- One plain browser page (`web/`) served by both APIs, with a C# / Rust switch.
- `spec/credit-check-cases.json`: 21 frozen cases (13 decisions, 8 errors) run against all three.
- All money is whole cents in 64-bit integers. All data (`data/customers.json`) is synthetic.

The rules, cases and API contract are in
[docs/superpowers/specs/2026-11-29-credit-check-design.md](docs/superpowers/specs/2026-11-29-credit-check-design.md).

## Screenshots

Case CC-03 (C001, order 2500.01, one cent over the available credit):

![Delphi desktop app showing a hold](docs/screenshots/delphi-hold.png)

![Browser page showing the same hold](docs/screenshots/web-hold.jpg)

## Running it locally

```powershell
./scripts/build-delphi.ps1        # dcc32 --no-config; outputs to delphi/bin (git-ignored)
dotnet run --project csharp/src/WholesaleOrderDesk.Api   # :5101
cargo run --manifest-path rust/Cargo.toml                # :5102
./scripts/check.ps1 -Target all
./scripts/demo-pending-bug.ps1
```

`./scripts/check-all.ps1` does the lot in one go: it builds Delphi, runs the unit tests of all
three stacks, starts both APIs, runs the shared cases, and stops the APIs again (also on
failure). Open http://localhost:5101 or http://localhost:5102 for the browser page.

Requirements: PowerShell 7, RAD Studio 10.2 (Delphi), the .NET 10 SDK and a Rust stable toolchain.

### Building on Windows (Rust)

`rust/Cargo.lock` deliberately pins older versions of tokio (1.44.2), tokio-util, mio,
parking_lot, parking_lot_core and socket2, because the machine this was developed on builds with
the GNU host toolchain (no MSVC), which lacks the `dlltool` that newer windows-sys / windows-link
need. Do not run a blanket `cargo update` there. With the MSVC build tools installed the pins can
be lifted. CI builds with `--locked`.

## Continuous integration

GitHub Actions (push and pull request) runs two jobs on `ubuntu-latest`: C# (xUnit tests, start
the API, run the shared cases) and Rust (`cargo test`, build, start the API, run the shared
cases). **Delphi is built and checked locally only**, because hosted runners have no Delphi
compiler. CI therefore says nothing about the Delphi implementation.

## Failure demonstration

`./scripts/demo-pending-bug.ps1` copies the C# solution to a scratch folder, changes the one
line that filters cleared payments so that pending payments count as cleared, runs the shared
cases against the modified API, and deletes the copy. The demo passes only if exactly the
expected 8 cases fail (CC-01 to CC-07 and CC-12, with the exact fields listed in
`spec/demo-pending-bug-expected.json`) and nothing else does. The headline is CC-04: a $3,000.00
order approved against $2,500.00 of real available credit. This shows the shared cases detect
that mistake; it does not show they detect every possible one.

## Measured result

Run on 29 November 2026 on one Windows 10 machine (RAD Studio 10.2, .NET 10 SDK, Rust stable on
the GNU host toolchain), with `check-all.ps1` and then the demo:

- delphi: 21/21 passed
- csharp: 21/21 passed
- rust: 21/21 passed
- `check-all.ps1` exit code 0; unit tests: DUnitX 39 passed, xUnit 52 passed, cargo 21 passed
  (13 in the library, 8 in the API tests)
- `demo-pending-bug.ps1`: "Demo passed: exactly the expected 8 cases failed" (csharp: 13/21)

Not proven: behaviour on other machines or operating systems for Delphi (Windows only here),
the Windows runtime of the C# and Rust APIs (CI runs them on Linux only), and the browser page
(only the CC-03 hold state was captured in one browser).

## Later releases

Not part of release 1, each to be added to the existing apps: an overdue-invoice rule, quantity
pricing, stock allocation, partial fulfilment and order amendments. Also out of scope for now:
editing customers, invoices or payments, a database, authentication and deployment.
