# Release 12 order history implementation plan

**Goal** Let a clerk inspect saved orders through a single Angular screen backed by SQL Server.

**Architecture** Keep the existing order API contracts as the comparison baseline. The opt-in ASP.NET Core history mode uses a dedicated EF Core context and seeds its orders from the shared scenarios. Angular owns the selected customer and order for the read-only view.

**Design** [Release 12 order history](../specs/2026-12-07-order-history-design.md)

1. Add SQL Server HTTP contract tests for OS-28, OS-29, OS-30 and OS-38, plus undated orders and explicit line ordering.
2. Implement the scoped history database, fixture seeding and read-only API mode. Keep the SQL integration project separate from the default cross-language runner.
3. Build the Angular screen and Playwright flow. Capture the synthetic order detail and document how to run and compare the demos.
4. Run the SQL Server and Playwright checks and the existing cross-language checks. Prepare the local review branch.
