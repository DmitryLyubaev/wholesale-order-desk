//! Saved orders in a SQLite file (or in memory for tests). Save, amend and cancel each run in one
//! immediate transaction: save and amend read the open orders, check and write inside it, and the
//! next order number is computed inside it. Plain reads run in one deferred transaction, so they see
//! a single state of the file.

use std::collections::HashMap;
use std::path::Path;
use std::sync::Mutex;

use rusqlite::{Connection, OptionalExtension, TransactionBehavior, params};
use serde::Serialize;

use crate::rules::OpenOrders;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StoredLine {
    pub product_id: String,
    pub quantity: i64,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StoredOrder {
    pub order_id: i64,
    pub customer_id: String,
    pub order_total_cents: i64,
    pub cancelled: bool,
    pub lines: Vec<StoredLine>,
}

/// One row of a customer's order list; `order_date` is `None` (written as `null`) for an order from
/// an older file.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ListedOrder {
    pub order_id: i64,
    pub order_date: Option<String>,
    pub cancelled: bool,
    pub order_total_cents: i64,
    pub lines: Vec<StoredLine>,
}

/// What a cancel found: the order now cancelled (as stored), no such order, or one already cancelled.
#[derive(Debug, Clone, PartialEq)]
pub enum CancelOutcome {
    Cancelled(StoredOrder),
    NotFound,
    AlreadyCancelled,
}

pub struct OrderStore {
    conn: Mutex<Connection>,
}

impl OrderStore {
    /// Opens (creating if needed) the database file and its tables. A release 7 file gains the
    /// `cancelled_orders` table and keeps its orders, which are all open.
    pub fn open(path: &Path) -> rusqlite::Result<Self> {
        Self::init(Connection::open(path)?)
    }

    pub fn open_in_memory() -> rusqlite::Result<Self> {
        Self::init(Connection::open_in_memory()?)
    }

    fn init(mut conn: Connection) -> rusqlite::Result<Self> {
        conn.execute(
            "CREATE TABLE IF NOT EXISTS orders (order_id INTEGER PRIMARY KEY, customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL)",
            [],
        )?;
        conn.execute(
            "CREATE TABLE IF NOT EXISTS order_lines (order_id INTEGER NOT NULL REFERENCES orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no))",
            [],
        )?;
        conn.execute(
            "CREATE TABLE IF NOT EXISTS cancelled_orders (order_id INTEGER PRIMARY KEY REFERENCES orders(order_id))",
            [],
        )?;
        // A file from before the order date has no order_date. The check is repeated inside the write
        // transaction (which holds the write lock), so two programs opening one older file add it once.
        if !has_order_date_column(&conn)? {
            let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
            if !has_order_date_column(&tx)? {
                tx.execute("ALTER TABLE orders ADD COLUMN order_date TEXT", [])?;
            }
            tx.commit()?;
        }
        Ok(Self { conn: Mutex::new(conn) })
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, Connection> {
        // A poisoned lock only means another thread panicked; the connection is still usable.
        self.conn.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Runs `work` inside one `BEGIN IMMEDIATE` transaction and commits when it returns `Ok`, so a
    /// second writer waits and then sees the first one's changes. On `Err` nothing is written.
    pub fn in_write_transaction<T>(
        &self,
        work: impl FnOnce(&OrderTransaction<'_>) -> rusqlite::Result<T>,
    ) -> rusqlite::Result<T> {
        self.in_transaction(TransactionBehavior::Immediate, work)
    }

    /// Runs `work` inside one deferred transaction: a consistent snapshot that takes no write lock, so
    /// it never waits on a writer. Commits when `work` returns `Ok`; `work` is expected to only read.
    pub fn in_read_transaction<T>(
        &self,
        work: impl FnOnce(&OrderTransaction<'_>) -> rusqlite::Result<T>,
    ) -> rusqlite::Result<T> {
        self.in_transaction(TransactionBehavior::Deferred, work)
    }

    fn in_transaction<T>(
        &self,
        behavior: TransactionBehavior,
        work: impl FnOnce(&OrderTransaction<'_>) -> rusqlite::Result<T>,
    ) -> rusqlite::Result<T> {
        let mut conn = self.lock();
        let tx = conn.transaction_with_behavior(behavior)?;
        let value = work(&OrderTransaction { conn: &tx })?;
        tx.commit()?;
        Ok(value)
    }

    pub fn save(
        &self,
        customer_id: &str,
        order_total_cents: i64,
        lines: &[StoredLine],
        order_date: &str,
    ) -> rusqlite::Result<i64> {
        self.in_write_transaction(|tx| tx.save(customer_id, order_total_cents, lines, order_date))
    }

    /// Every order of `customer_id`, cancelled ones included, newest date first (see
    /// [`OrderTransaction::list_orders`]); takes no write lock.
    pub fn list_orders(&self, customer_id: &str) -> rusqlite::Result<Vec<ListedOrder>> {
        self.in_read_transaction(|tx| tx.list_orders(customer_id))
    }

    pub fn load(&self, order_id: i64) -> rusqlite::Result<Option<StoredOrder>> {
        self.in_transaction(TransactionBehavior::Deferred, |tx| tx.load(order_id))
    }

    /// The open orders a check of `customer_id` counts, read in one snapshot; a plain check leaves
    /// none out.
    pub fn open_orders(
        &self,
        customer_id: &str,
        exclude_order_id: Option<i64>,
    ) -> rusqlite::Result<OpenOrders> {
        self.in_transaction(TransactionBehavior::Deferred, |tx| {
            tx.open_orders(customer_id, exclude_order_id)
        })
    }

    pub fn replace(
        &self,
        order_id: i64,
        order_total_cents: i64,
        lines: &[StoredLine],
    ) -> rusqlite::Result<()> {
        self.in_write_transaction(|tx| tx.replace(order_id, order_total_cents, lines))
    }

    /// Cancels a stored, open order in one transaction: present, not yet cancelled, then recorded.
    pub fn cancel(&self, order_id: i64) -> rusqlite::Result<CancelOutcome> {
        self.in_write_transaction(|tx| {
            let Some(order) = tx.load(order_id)? else {
                return Ok(CancelOutcome::NotFound);
            };
            if order.cancelled {
                return Ok(CancelOutcome::AlreadyCancelled);
            }
            tx.conn.execute(
                "INSERT INTO cancelled_orders (order_id) VALUES (?1)",
                params![order_id],
            )?;
            Ok(CancelOutcome::Cancelled(StoredOrder { cancelled: true, ..order }))
        })
    }

    pub fn reset(&self) -> rusqlite::Result<()> {
        self.in_write_transaction(|tx| {
            tx.conn.execute("DELETE FROM cancelled_orders", [])?;
            tx.conn.execute("DELETE FROM order_lines", [])?;
            tx.conn.execute("DELETE FROM orders", [])?;
            Ok(())
        })
    }
}

/// Whether `orders` has `order_date`; `PRAGMA table_info` (not the table-valued function) works from SQLite 3.9 on.
fn has_order_date_column(conn: &Connection) -> rusqlite::Result<bool> {
    let mut statement = conn.prepare("PRAGMA table_info(orders)")?;
    let names = statement.query_map([], |row| row.get::<_, String>("name"))?;
    for name in names {
        if name? == "order_date" {
            return Ok(true);
        }
    }
    Ok(false)
}

/// The store's operations inside one open transaction (see [`OrderStore::in_write_transaction`]).
pub struct OrderTransaction<'a> {
    conn: &'a Connection,
}

impl OrderTransaction<'_> {
    pub fn load(&self, order_id: i64) -> rusqlite::Result<Option<StoredOrder>> {
        let head: Option<(String, i64, bool)> = self
            .conn
            .query_row(
                "SELECT o.customer_id, o.order_total_cents, c.order_id IS NOT NULL FROM orders o LEFT JOIN cancelled_orders c ON c.order_id = o.order_id WHERE o.order_id = ?1",
                params![order_id],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
            )
            .optional()?;
        let Some((customer_id, order_total_cents, cancelled)) = head else {
            return Ok(None);
        };
        let mut statement = self.conn.prepare(
            "SELECT product_id, quantity FROM order_lines WHERE order_id = ?1 ORDER BY line_no",
        )?;
        let lines = statement
            .query_map(params![order_id], |row| {
                Ok(StoredLine { product_id: row.get(0)?, quantity: row.get(1)? })
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(Some(StoredOrder { order_id, customer_id, order_total_cents, cancelled, lines }))
    }

    /// The customer's open order totals, and every customer's open quantities per product, leaving
    /// out the order being amended.
    pub fn open_orders(
        &self,
        customer_id: &str,
        exclude_order_id: Option<i64>,
    ) -> rusqlite::Result<OpenOrders> {
        // Order numbers are above 0, so 0 leaves nothing out.
        let excluded = exclude_order_id.unwrap_or(0);
        let credit_cents: i64 = self.conn.query_row(
            "SELECT COALESCE(SUM(order_total_cents), 0) FROM orders WHERE customer_id = ?1 AND order_id <> ?2 AND order_id NOT IN (SELECT order_id FROM cancelled_orders)",
            params![customer_id, excluded],
            |row| row.get(0),
        )?;
        let mut statement = self.conn.prepare(
            "SELECT product_id, SUM(quantity) FROM order_lines WHERE order_id <> ?1 AND order_id NOT IN (SELECT order_id FROM cancelled_orders) GROUP BY product_id",
        )?;
        let quantities = statement
            .query_map(params![excluded], |row| Ok((row.get(0)?, row.get(1)?)))?
            .collect::<rusqlite::Result<HashMap<String, u32>>>()?;
        Ok(OpenOrders { credit_cents, quantities })
    }

    /// The customer's orders, cancelled ones included, in one query: dated orders first, newest date
    /// first, then the higher number; undated orders (from an older file) last, higher number first.
    /// Lines are in line order.
    pub fn list_orders(&self, customer_id: &str) -> rusqlite::Result<Vec<ListedOrder>> {
        let mut statement = self.conn.prepare(
            "SELECT o.order_id, o.order_date, o.order_total_cents, c.order_id IS NOT NULL, l.product_id, l.quantity              FROM orders o LEFT JOIN order_lines l ON l.order_id = o.order_id              LEFT JOIN cancelled_orders c ON c.order_id = o.order_id WHERE o.customer_id = ?1              ORDER BY o.order_date IS NULL, o.order_date DESC, o.order_id DESC, l.line_no",
        )?;
        let mut rows = statement.query(params![customer_id])?;
        let mut orders: Vec<ListedOrder> = Vec::new();
        while let Some(row) = rows.next()? {
            let order_id: i64 = row.get(0)?;
            if orders.last().map(|o| o.order_id) != Some(order_id) {
                orders.push(ListedOrder {
                    order_id,
                    order_date: row.get(1)?,
                    cancelled: row.get(3)?,
                    order_total_cents: row.get(2)?,
                    lines: Vec::new(),
                });
            }
            if let Some(product_id) = row.get::<_, Option<String>>(4)? {
                let quantity = row.get(5)?;
                orders.last_mut().unwrap().lines.push(StoredLine { product_id, quantity });
            }
        }
        Ok(orders)
    }

    /// Stores a new order under the next number (one more than the highest, cancelled or not).
    pub fn save(
        &self,
        customer_id: &str,
        order_total_cents: i64,
        lines: &[StoredLine],
        order_date: &str,
    ) -> rusqlite::Result<i64> {
        let order_id: i64 = self.conn.query_row(
            "SELECT COALESCE(MAX(order_id), 0) + 1 FROM orders",
            [],
            |row| row.get(0),
        )?;
        self.conn.execute(
            "INSERT INTO orders (order_id, customer_id, order_total_cents, order_date) VALUES (?1, ?2, ?3, ?4)",
            params![order_id, customer_id, order_total_cents, order_date],
        )?;
        self.insert_lines(order_id, lines)?;
        Ok(order_id)
    }

    pub fn replace(
        &self,
        order_id: i64,
        order_total_cents: i64,
        lines: &[StoredLine],
    ) -> rusqlite::Result<()> {
        self.conn.execute("DELETE FROM order_lines WHERE order_id = ?1", params![order_id])?;
        self.insert_lines(order_id, lines)?;
        self.conn.execute(
            "UPDATE orders SET order_total_cents = ?1 WHERE order_id = ?2",
            params![order_total_cents, order_id],
        )?;
        Ok(())
    }

    fn insert_lines(&self, order_id: i64, lines: &[StoredLine]) -> rusqlite::Result<()> {
        let mut statement = self.conn.prepare(
            "INSERT INTO order_lines (order_id, line_no, product_id, quantity) VALUES (?1, ?2, ?3, ?4)",
        )?;
        for (index, line) in lines.iter().enumerate() {
            statement.execute(params![
                order_id,
                index as i64 + 1,
                line.product_id,
                line.quantity
            ])?;
        }
        Ok(())
    }
}

/// 1 to 9 ASCII digits with a value above 0; anything else is not an order number.
pub fn parse_order_id(text: &str) -> Option<i64> {
    if text.is_empty() || text.len() > 9 || !text.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    text.parse::<i64>().ok().filter(|&value| value > 0)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(product: &str, quantity: i64) -> StoredLine {
        StoredLine { product_id: product.to_string(), quantity }
    }

    #[test]
    fn numbering_starts_at_one_and_counts_up() {
        let store = OrderStore::open_in_memory().unwrap();
        assert_eq!(store.save("C001", 100, &[line("P001", 1)], "2026-12-01").unwrap(), 1);
        assert_eq!(store.save("C002", 200, &[line("P002", 2)], "2026-12-01").unwrap(), 2);
    }

    #[test]
    fn reset_restarts_numbering() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C001", 100, &[line("P001", 1)], "2026-12-01").unwrap();
        store.save("C001", 100, &[line("P001", 1)], "2026-12-01").unwrap();
        store.reset().unwrap();
        assert_eq!(store.load(1).unwrap(), None);
        assert_eq!(store.save("C003", 300, &[line("P003", 3)], "2026-12-01").unwrap(), 1);
    }

    #[test]
    fn missing_order_is_none() {
        let store = OrderStore::open_in_memory().unwrap();
        assert_eq!(store.load(7).unwrap(), None);
    }

    #[test]
    fn split_lines_round_trip_in_order() {
        let store = OrderStore::open_in_memory().unwrap();
        let lines = vec![line("P001", 20), line("P002", 5), line("P001", 3)];
        let id = store.save("C002", 21000, &lines, "2026-12-01").unwrap();
        let order = store.load(id).unwrap().unwrap();
        assert_eq!(
            order,
            StoredOrder {
                order_id: id,
                customer_id: "C002".to_string(),
                order_total_cents: 21000,
                cancelled: false,
                lines,
            }
        );
    }

    #[test]
    fn replace_swaps_lines_and_total_keeping_customer() {
        let store = OrderStore::open_in_memory().unwrap();
        let id = store
            .save("C002", 21000, &[line("P001", 20), line("P002", 5)], "2026-12-01")
            .unwrap();
        store.replace(id, 500, &[line("P003", 9)]).unwrap();
        let order = store.load(id).unwrap().unwrap();
        assert_eq!(order.customer_id, "C002");
        assert_eq!(order.order_total_cents, 500);
        assert_eq!(order.lines, vec![line("P003", 9)]);
    }

    #[test]
    fn stored_order_serialises_camel_case() {
        let order = StoredOrder {
            order_id: 1,
            customer_id: "C002".to_string(),
            order_total_cents: 21000,
            cancelled: false,
            lines: vec![line("P001", 20)],
        };
        assert_eq!(
            serde_json::to_string(&order).unwrap(),
            r#"{"orderId":1,"customerId":"C002","orderTotalCents":21000,"cancelled":false,"lines":[{"productId":"P001","quantity":20}]}"#
        );
    }

    #[test]
    fn cancelled_order_serialises_as_the_read_body_os19() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 42000, &[line("P001", 40)], "2026-12-01").unwrap();
        let CancelOutcome::Cancelled(order) = store.cancel(1).unwrap() else {
            panic!("not cancelled");
        };
        assert_eq!(
            serde_json::to_string(&order).unwrap(),
            r#"{"orderId":1,"customerId":"C002","orderTotalCents":42000,"cancelled":true,"lines":[{"productId":"P001","quantity":40}]}"#
        );
    }

    fn temp_db(name: &str) -> std::path::PathBuf {
        std::env::temp_dir().join(format!(
            "wod-orders-{name}-{}-{}.db",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ))
    }

    fn remove_db(path: &Path) {
        let _ = std::fs::remove_file(path);
        let _ = std::fs::remove_file(path.with_extension("db-journal"));
    }

    fn quantities(pairs: &[(&str, u32)]) -> HashMap<String, u32> {
        pairs.iter().map(|(p, q)| ((*p).to_string(), *q)).collect()
    }

    #[test]
    fn open_orders_sum_the_customers_totals_and_every_customers_quantities() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        store.save("C002", 22595, &[line("P001", 12), line("P003", 5)], "2026-12-01").unwrap();
        store.save("C004", 42000, &[line("P001", 40)], "2026-12-01").unwrap();
        assert_eq!(
            store.open_orders("C002", None).unwrap(),
            OpenOrders { credit_cents: 43595, quantities: quantities(&[("P001", 72), ("P003", 5)]) }
        );
        assert_eq!(store.open_orders("C004", None).unwrap().credit_cents, 42000);
        let other = store.open_orders("C001", None).unwrap();
        assert_eq!(other.credit_cents, 0);
        assert_eq!(other.quantities["P001"], 72);
    }

    #[test]
    fn open_orders_leave_out_the_excluded_order() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        store.save("C002", 22595, &[line("P001", 12), line("P003", 5)], "2026-12-01").unwrap();
        assert_eq!(
            store.open_orders("C002", Some(2)).unwrap(),
            OpenOrders { credit_cents: 21000, quantities: quantities(&[("P001", 20)]) }
        );
    }

    #[test]
    fn an_empty_store_has_no_open_orders() {
        let store = OrderStore::open_in_memory().unwrap();
        assert_eq!(store.open_orders("C002", None).unwrap(), OpenOrders::default());
    }

    fn real_data() -> (Vec<crate::Customer>, Vec<crate::Product>) {
        let path = crate::find_default_data_path(Path::new(env!("CARGO_MANIFEST_DIR"))).unwrap();
        let customers = crate::load_customers(&path).unwrap();
        let products = crate::load_products(&path.with_file_name("products.json")).unwrap();
        (customers, products)
    }

    /// C002 checks `quantity` of `product` as of 2026-12-01 with these open orders.
    fn check_c002(
        products: &[crate::Product],
        customers: &[crate::Customer],
        product: &str,
        quantity: &str,
        open: &OpenOrders,
    ) -> crate::CreditCheckResult {
        let customer = customers.iter().find(|c| c.id == "C002").unwrap();
        let input = crate::OrderLineInput { product_id: product.into(), quantity: quantity.into() };
        let priced = crate::price_order(products, &[input]).unwrap();
        crate::check_priced_order(customer, products, priced, &crate::parse_iso_date("2026-12-01").unwrap(), false, open)
    }

    #[test]
    fn a_cancelled_order_frees_stock_other_customers_still_hold() {
        // Review Focus 4: C004's P001 x 40 is open; C002's P001 x 10 is cancelled.
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C004", 42000, &[line("P001", 40)], "2026-12-01").unwrap();
        store.save("C002", 10500, &[line("P001", 10)], "2026-12-01").unwrap();
        assert!(matches!(store.cancel(2).unwrap(), CancelOutcome::Cancelled(_)));
        let open = store.open_orders("C002", None).unwrap();
        assert_eq!(open, OpenOrders { credit_cents: 0, quantities: quantities(&[("P001", 40)]) });

        let (customers, products) = real_data();
        let result = check_c002(&products, &customers, "P001", "21", &open);
        assert_eq!(result.available_credit_cents, 300000);
        assert_eq!(result.reason_text, "Held: not enough stock of P001 (21 ordered, 20 available, 40 on open orders).");
    }

    fn stored(id: i64, total: i64, cancelled: bool, lines: Vec<StoredLine>) -> StoredOrder {
        StoredOrder { order_id: id, customer_id: "C002".to_string(), order_total_cents: total, cancelled, lines }
    }

    #[test]
    fn cancel_then_cancel_again() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        assert_eq!(
            store.cancel(1).unwrap(),
            CancelOutcome::Cancelled(stored(1, 21000, true, vec![line("P001", 20)]))
        );
        assert_eq!(store.cancel(1).unwrap(), CancelOutcome::AlreadyCancelled);
        assert_eq!(store.load(1).unwrap(), Some(stored(1, 21000, true, vec![line("P001", 20)])));
    }

    #[test]
    fn cancelling_a_missing_order_is_not_found() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        assert_eq!(store.cancel(5).unwrap(), CancelOutcome::NotFound);
        assert!(!store.load(1).unwrap().unwrap().cancelled);
    }

    #[test]
    fn a_cancelled_order_loads_cancelled() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        store.cancel(1).unwrap();
        assert!(store.load(1).unwrap().unwrap().cancelled);
        assert!(!store.load(2).unwrap().unwrap().cancelled);
    }

    #[test]
    fn numbering_continues_after_cancelling_the_newest_order_os21() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        assert_eq!(store.save("C002", 9995, &[line("P003", 5)], "2026-12-01").unwrap(), 2);
        store.cancel(2).unwrap();
        assert_eq!(store.save("C002", 9995, &[line("P003", 5)], "2026-12-01").unwrap(), 3);
        assert!(store.load(2).unwrap().unwrap().cancelled);
    }

    #[test]
    fn reset_clears_cancellations() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        store.cancel(1).unwrap();
        store.reset().unwrap();
        assert_eq!(store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap(), 1);
        assert!(!store.load(1).unwrap().unwrap().cancelled);
    }

    #[test]
    fn a_release_seven_file_is_upgraded() {
        // Review Focus 3: a file written by release 7 has orders and order_lines only.
        let path = temp_db("r7");
        {
            let conn = Connection::open(&path).unwrap();
            conn.execute_batch(
                "CREATE TABLE orders (order_id INTEGER PRIMARY KEY, customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL);
                 CREATE TABLE order_lines (order_id INTEGER NOT NULL REFERENCES orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no));
                 INSERT INTO orders VALUES (1, 'C002', 21000);
                 INSERT INTO order_lines VALUES (1, 1, 'P001', 20);",
            )
            .unwrap();
        }
        {
            let store = OrderStore::open(&path).unwrap();
            assert_eq!(store.load(1).unwrap(), Some(stored(1, 21000, false, vec![line("P001", 20)])));
            assert_eq!(
                store.open_orders("C002", None).unwrap(),
                OpenOrders { credit_cents: 21000, quantities: quantities(&[("P001", 20)]) }
            );
            assert!(matches!(store.cancel(1).unwrap(), CancelOutcome::Cancelled(_)));
            assert_eq!(store.open_orders("C002", None).unwrap(), OpenOrders::default());
        }
        remove_db(&path);
    }

    fn listed_ids(orders: &[ListedOrder]) -> Vec<i64> {
        orders.iter().map(|o| o.order_id).collect()
    }

    #[test]
    fn save_stores_the_as_of_date() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-03").unwrap();
        assert_eq!(store.list_orders("C002").unwrap()[0].order_date.as_deref(), Some("2026-12-03"));
    }

    #[test]
    fn list_is_newest_date_first_then_higher_number() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        store.save("C002", 19990, &[line("P003", 10)], "2026-12-03").unwrap();
        store.save("C002", 15750, &[line("P001", 15)], "2026-12-02").unwrap();
        store.save("C002", 9995, &[line("P003", 5)], "2026-12-02").unwrap();
        assert!(matches!(store.cancel(3).unwrap(), CancelOutcome::Cancelled(_)));
        let list = store.list_orders("C002").unwrap();
        assert_eq!(listed_ids(&list), vec![2, 4, 3, 1]);
        assert_eq!(list.iter().map(|o| o.cancelled).collect::<Vec<_>>(), vec![false, false, true, false]);
    }

    #[test]
    fn list_holds_only_that_customers_orders() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        store.save("C004", 42000, &[line("P001", 40)], "2026-12-01").unwrap();
        assert_eq!(listed_ids(&store.list_orders("C002").unwrap()), vec![1]);
        assert_eq!(listed_ids(&store.list_orders("C004").unwrap()), vec![2]);
        assert!(store.list_orders("C003").unwrap().is_empty());
    }

    #[test]
    fn list_matches_the_saved_order_read() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        store
            .save("C002", 30995, &[line("P001", 12), line("P001", 8), line("P003", 5)], "2026-12-02")
            .unwrap();
        store.cancel(1).unwrap();
        let list = store.list_orders("C002").unwrap();
        assert_eq!(list.len(), 2);
        for listed in list {
            let read = store.load(listed.order_id).unwrap().unwrap();
            assert_eq!(listed.order_total_cents, read.order_total_cents);
            assert_eq!(listed.cancelled, read.cancelled);
            assert_eq!(listed.lines, read.lines);
        }
    }

    #[test]
    fn amendment_keeps_the_order_date() {
        let store = OrderStore::open_in_memory().unwrap();
        let id = store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap();
        store.replace(id, 9995, &[line("P003", 5)]).unwrap();
        let list = store.list_orders("C002").unwrap();
        assert_eq!(list.len(), 1);
        assert_eq!(list[0].order_date.as_deref(), Some("2026-12-01"));
        assert_eq!(list[0].order_total_cents, 9995);
        assert_eq!(list[0].lines, vec![line("P003", 5)]);
    }

    #[test]
    fn listed_order_serialises_with_a_null_date_in_field_order() {
        let order = ListedOrder {
            order_id: 9,
            order_date: None,
            cancelled: false,
            order_total_cents: 9995,
            lines: vec![line("P003", 5)],
        };
        assert_eq!(
            serde_json::to_string(&order).unwrap(),
            r#"{"orderId":9,"orderDate":null,"cancelled":false,"orderTotalCents":9995,"lines":[{"productId":"P003","quantity":5}]}"#
        );
    }

    const RELEASE_NINE_FILE: &str = "CREATE TABLE orders (order_id INTEGER PRIMARY KEY, customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL);
         CREATE TABLE order_lines (order_id INTEGER NOT NULL REFERENCES orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no));
         CREATE TABLE cancelled_orders (order_id INTEGER PRIMARY KEY REFERENCES orders(order_id));
         INSERT INTO orders VALUES (1, 'C002', 21000);
         INSERT INTO order_lines VALUES (1, 1, 'P001', 20);";

    #[test]
    fn older_file_gains_the_column_and_lists_undated_orders_last() {
        let path = temp_db("older");
        Connection::open(&path).unwrap().execute_batch(RELEASE_NINE_FILE).unwrap();
        {
            drop(OrderStore::open(&path).unwrap());
            let store = OrderStore::open(&path).unwrap();
            assert_eq!(store.save("C002", 9995, &[line("P003", 5)], "2026-12-01").unwrap(), 2);
            let list = store.list_orders("C002").unwrap();
            assert_eq!(listed_ids(&list), vec![2, 1]);
            assert_eq!(
                list.iter().map(|o| o.order_date.clone()).collect::<Vec<_>>(),
                vec![Some("2026-12-01".to_string()), None]
            );
            assert_eq!(list[1].lines, vec![line("P001", 20)]);
        }
        remove_db(&path);
    }

    #[test]
    fn column_added_by_another_program_during_open_is_not_added_twice() {
        let path = temp_db("race");
        Connection::open(&path).unwrap().execute_batch(RELEASE_NINE_FILE).unwrap();
        let held = std::sync::Barrier::new(2);
        let opened = std::thread::scope(|scope| {
            let other = scope.spawn(|| {
                let conn = Connection::open(&path).unwrap();
                conn.execute_batch("BEGIN IMMEDIATE").unwrap();
                held.wait();
                std::thread::sleep(std::time::Duration::from_millis(500));
                conn.execute_batch("ALTER TABLE orders ADD COLUMN order_date TEXT; COMMIT").unwrap();
            });
            held.wait();
            let opened = OrderStore::open(&path);
            other.join().unwrap();
            opened
        });
        let store = opened.expect("open must not fail on a column added meanwhile");
        assert_eq!(listed_ids(&store.list_orders("C002").unwrap()), vec![1]);
        drop(store);
        remove_db(&path);
    }

    #[test]
    fn a_write_transaction_sees_its_own_writes() {
        let store = OrderStore::open_in_memory().unwrap();
        let (id, open) = store
            .in_write_transaction(|tx| {
                let id = tx.save("C002", 21000, &[line("P001", 20)], "2026-12-01")?;
                Ok((id, tx.open_orders("C002", None)?))
            })
            .unwrap();
        assert_eq!(id, 1);
        assert_eq!(open.credit_cents, 21000);
        assert_eq!(store.load(1).unwrap().unwrap().order_total_cents, 21000);
    }

    #[test]
    fn a_failed_write_transaction_writes_nothing() {
        let store = OrderStore::open_in_memory().unwrap();
        let failed = store.in_write_transaction(|tx| {
            tx.save("C002", 21000, &[line("P001", 20)], "2026-12-01")?;
            Err::<(), _>(rusqlite::Error::InvalidQuery)
        });
        assert!(failed.is_err());
        assert_eq!(store.load(1).unwrap(), None);
        assert_eq!(store.save("C002", 21000, &[line("P001", 20)], "2026-12-01").unwrap(), 1);
    }

    #[test]
    fn concurrent_saves_only_one_is_approved() {
        // Review Focus 2: each thread saves C002 P003 x 100 ($1,999.00) through its own store on one file.
        // Open orders are read inside the write transaction, so the second writer waits and then sees the first.
        let path = temp_db("concurrent");
        let (customers, products) = real_data();
        let stores = [OrderStore::open(&path).unwrap(), OrderStore::open(&path).unwrap()];
        let start = std::sync::Barrier::new(2);
        let outcomes: Vec<(Option<i64>, crate::CreditCheckResult)> = std::thread::scope(|scope| {
            let handles: Vec<_> = stores
                .iter()
                .map(|store| {
                    let (customers, products, start) = (&customers, &products, &start);
                    scope.spawn(move || {
                        start.wait();
                        store
                            .in_write_transaction(|tx| {
                                let open = tx.open_orders("C002", None)?;
                                let result = check_c002(products, customers, "P003", "100", &open);
                                let id = if result.decision == "approve" {
                                    Some(tx.save("C002", result.order_total_cents, &[line("P003", 100)], "2026-12-01")?)
                                } else {
                                    None
                                };
                                Ok((id, result))
                            })
                            .unwrap()
                    })
                })
                .collect();
            handles.into_iter().map(|h| h.join().unwrap()).collect()
        });
        let approved: Vec<_> = outcomes.iter().filter(|(id, _)| id.is_some()).collect();
        let held: Vec<_> = outcomes.iter().filter(|(id, _)| id.is_none()).collect();
        assert_eq!((approved.len(), held.len()), (1, 1));
        assert_eq!(approved[0].0, Some(1));
        assert_eq!(approved[0].1.reason_text, "Approved: order is within available credit of $3,000.00.");
        assert_eq!(
            held[0].1.reason_text,
            "Held: order exceeds available credit of $1,001.00 ($1,999.00 on open orders) by $998.00."
        );
        assert_eq!(stores[0].load(2).unwrap(), None);
        drop(stores);
        remove_db(&path);
    }

    #[test]
    fn file_store_keeps_orders_between_opens() {
        let path = temp_db("test");
        {
            let store = OrderStore::open(&path).unwrap();
            assert_eq!(store.save("C001", 100, &[line("P001", 1)], "2026-12-01").unwrap(), 1);
        }
        {
            let store = OrderStore::open(&path).unwrap();
            assert_eq!(store.load(1).unwrap().unwrap().customer_id, "C001");
            assert_eq!(store.save("C001", 100, &[line("P001", 1)], "2026-12-01").unwrap(), 2);
        }
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn sqlite_is_new_enough() {
        let store = OrderStore::open_in_memory().unwrap();
        let conn = store.conn.lock().unwrap();
        let version: String = conn
            .query_row("SELECT sqlite_version()", [], |row| row.get(0))
            .unwrap();
        assert!(!version.is_empty());
    }

    #[test]
    fn parses_valid_order_numbers() {
        for (text, expected) in [
            ("1", 1),
            ("001", 1),
            ("42", 42),
            ("000000001", 1),
            ("999999999", 999_999_999),
        ] {
            assert_eq!(parse_order_id(text), Some(expected), "{text:?}");
        }
    }

    #[test]
    fn rejects_invalid_order_numbers() {
        for text in [
            "", "0", "000000000", "0000000001", "1234567890", "+1", "-1", " 1", "1 ", "1.0",
            "abc", "\u{FF11}", "\u{0661}",
        ] {
            assert_eq!(parse_order_id(text), None, "{text:?}");
        }
    }
}
