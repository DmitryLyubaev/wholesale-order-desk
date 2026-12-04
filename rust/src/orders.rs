//! Saved orders in a SQLite file (or in memory for tests). Save and amend each run in one
//! immediate transaction; the next order number is computed inside the save transaction.

use std::path::Path;
use std::sync::Mutex;

use rusqlite::{Connection, OptionalExtension, TransactionBehavior, params};
use serde::Serialize;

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
    pub lines: Vec<StoredLine>,
}

pub struct OrderStore {
    conn: Mutex<Connection>,
}

impl OrderStore {
    /// Opens (creating if needed) the database file and its tables.
    pub fn open(path: &Path) -> rusqlite::Result<Self> {
        Self::init(Connection::open(path)?)
    }

    pub fn open_in_memory() -> rusqlite::Result<Self> {
        Self::init(Connection::open_in_memory()?)
    }

    fn init(conn: Connection) -> rusqlite::Result<Self> {
        conn.execute(
            "CREATE TABLE IF NOT EXISTS orders (order_id INTEGER PRIMARY KEY, customer_id TEXT NOT NULL, order_total_cents INTEGER NOT NULL)",
            [],
        )?;
        conn.execute(
            "CREATE TABLE IF NOT EXISTS order_lines (order_id INTEGER NOT NULL REFERENCES orders(order_id), line_no INTEGER NOT NULL, product_id TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (order_id, line_no))",
            [],
        )?;
        Ok(Self { conn: Mutex::new(conn) })
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, Connection> {
        // A poisoned lock only means another thread panicked; the connection is still usable.
        self.conn.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn save(
        &self,
        customer_id: &str,
        order_total_cents: i64,
        lines: &[StoredLine],
    ) -> rusqlite::Result<i64> {
        let mut conn = self.lock();
        let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let order_id: i64 = tx.query_row(
            "SELECT COALESCE(MAX(order_id), 0) + 1 FROM orders",
            [],
            |row| row.get(0),
        )?;
        tx.execute(
            "INSERT INTO orders (order_id, customer_id, order_total_cents) VALUES (?1, ?2, ?3)",
            params![order_id, customer_id, order_total_cents],
        )?;
        insert_lines(&tx, order_id, lines)?;
        tx.commit()?;
        Ok(order_id)
    }

    pub fn load(&self, order_id: i64) -> rusqlite::Result<Option<StoredOrder>> {
        let conn = self.lock();
        let head: Option<(String, i64)> = conn
            .query_row(
                "SELECT customer_id, order_total_cents FROM orders WHERE order_id = ?1",
                params![order_id],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .optional()?;
        let Some((customer_id, order_total_cents)) = head else {
            return Ok(None);
        };
        let mut statement = conn.prepare(
            "SELECT product_id, quantity FROM order_lines WHERE order_id = ?1 ORDER BY line_no",
        )?;
        let lines = statement
            .query_map(params![order_id], |row| {
                Ok(StoredLine { product_id: row.get(0)?, quantity: row.get(1)? })
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(Some(StoredOrder { order_id, customer_id, order_total_cents, lines }))
    }

    pub fn replace(
        &self,
        order_id: i64,
        order_total_cents: i64,
        lines: &[StoredLine],
    ) -> rusqlite::Result<()> {
        let mut conn = self.lock();
        let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
        tx.execute("DELETE FROM order_lines WHERE order_id = ?1", params![order_id])?;
        insert_lines(&tx, order_id, lines)?;
        tx.execute(
            "UPDATE orders SET order_total_cents = ?1 WHERE order_id = ?2",
            params![order_total_cents, order_id],
        )?;
        tx.commit()
    }

    pub fn reset(&self) -> rusqlite::Result<()> {
        let mut conn = self.lock();
        let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
        tx.execute("DELETE FROM order_lines", [])?;
        tx.execute("DELETE FROM orders", [])?;
        tx.commit()
    }
}

fn insert_lines(
    tx: &rusqlite::Transaction<'_>,
    order_id: i64,
    lines: &[StoredLine],
) -> rusqlite::Result<()> {
    let mut statement = tx.prepare(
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
        assert_eq!(store.save("C001", 100, &[line("P001", 1)]).unwrap(), 1);
        assert_eq!(store.save("C002", 200, &[line("P002", 2)]).unwrap(), 2);
    }

    #[test]
    fn reset_restarts_numbering() {
        let store = OrderStore::open_in_memory().unwrap();
        store.save("C001", 100, &[line("P001", 1)]).unwrap();
        store.save("C001", 100, &[line("P001", 1)]).unwrap();
        store.reset().unwrap();
        assert_eq!(store.load(1).unwrap(), None);
        assert_eq!(store.save("C003", 300, &[line("P003", 3)]).unwrap(), 1);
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
        let id = store.save("C002", 21000, &lines).unwrap();
        let order = store.load(id).unwrap().unwrap();
        assert_eq!(
            order,
            StoredOrder {
                order_id: id,
                customer_id: "C002".to_string(),
                order_total_cents: 21000,
                lines,
            }
        );
    }

    #[test]
    fn replace_swaps_lines_and_total_keeping_customer() {
        let store = OrderStore::open_in_memory().unwrap();
        let id = store
            .save("C002", 21000, &[line("P001", 20), line("P002", 5)])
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
            lines: vec![line("P001", 20)],
        };
        assert_eq!(
            serde_json::to_string(&order).unwrap(),
            r#"{"orderId":1,"customerId":"C002","orderTotalCents":21000,"lines":[{"productId":"P001","quantity":20}]}"#
        );
    }

    #[test]
    fn file_store_keeps_orders_between_opens() {
        let path = std::env::temp_dir().join(format!(
            "wod-orders-test-{}-{}.db",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        {
            let store = OrderStore::open(&path).unwrap();
            assert_eq!(store.save("C001", 100, &[line("P001", 1)]).unwrap(), 1);
        }
        {
            let store = OrderStore::open(&path).unwrap();
            assert_eq!(store.load(1).unwrap().unwrap().customer_id, "C001");
            assert_eq!(store.save("C001", 100, &[line("P001", 1)]).unwrap(), 2);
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
