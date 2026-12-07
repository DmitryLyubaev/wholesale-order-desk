# Release 12 order history

A clerk can select a fixture customer, see their saved orders, and open an order to inspect its status, lines and total. Angular clears the current list and detail when the customer changes and cancels pending requests for the previous selection.

The existing ASP.NET Core host gains an opt-in read-only mode. Its two saved-order routes keep the existing DTOs, error responses and sorting. An EF Core context stores synthetic order snapshots in a dedicated local SQL Server database. The normal SQLite-backed workflow remains the default. The customer and product labels come from the existing JSON fixtures, and the SQL demo is seeded from the existing OS-38 scenario.

Test the routes using real SQL Server and the repository's comparison fixtures. Use one Playwright flow to open an order and switch to the empty customer. Capture the populated screen and document the walkthrough. Run the existing cross-language checks and keep the review branch local.
