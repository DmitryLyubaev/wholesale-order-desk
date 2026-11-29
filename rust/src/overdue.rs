use crate::date::{IsoDate, day_number};
use crate::rules::{Customer, Invoice, InvoiceStatus, cleared_payments_cents};

pub struct OverdueSummary {
    pub overdue_cents: i64,
    /// Oldest overdue invoice id and its days past due.
    pub oldest: Option<(String, i64)>,
}

/// Allocates the cleared total to open invoices oldest-first, then sums what is
/// unpaid on invoices more than 30 days past due as of `as_of`.
pub fn summarise_overdue(c: &Customer, as_of: &IsoDate) -> OverdueSummary {
    let mut open: Vec<&Invoice> = c
        .invoices
        .iter()
        .filter(|i| i.status == InvoiceStatus::Open)
        .collect();
    open.sort_by(|a, b| (day_number(&a.due_date), &a.id).cmp(&(day_number(&b.due_date), &b.id)));

    let as_of_day = day_number(as_of);
    let mut remaining = cleared_payments_cents(c);
    let mut overdue_cents = 0;
    let mut overdue: Vec<&Invoice> = Vec::new();
    for invoice in &open {
        let absorbed = remaining.min(invoice.amount_cents).max(0);
        remaining -= absorbed;
        let unpaid = invoice.amount_cents - absorbed;
        if unpaid > 0 && as_of_day - day_number(&invoice.due_date) > 30 {
            overdue_cents += unpaid;
            overdue.push(invoice);
        }
    }
    // Oldest overdue: smallest (due date, id), picked on its own rather than from the allocation order.
    let oldest = overdue
        .iter()
        .min_by_key(|i| (day_number(&i.due_date), i.id.clone()))
        .map(|i| (i.id.clone(), as_of_day - day_number(&i.due_date)));
    OverdueSummary {
        overdue_cents,
        oldest,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::date::parse_iso_date;
    use crate::rules::{Payment, PaymentStatus};
    use std::path::Path;

    fn c001() -> Customer {
        let path = crate::find_default_data_path(Path::new(env!("CARGO_MANIFEST_DIR"))).unwrap();
        crate::load_customers(&path)
            .unwrap()
            .into_iter()
            .find(|c| c.id == "C001")
            .unwrap()
    }

    fn inv(id: &str, cents: i64, due: &str, status: InvoiceStatus) -> Invoice {
        Invoice {
            id: id.into(),
            amount_cents: cents,
            status,
            due_date: parse_iso_date(due).unwrap(),
        }
    }

    fn cust(invoices: Vec<Invoice>, cleared: &[i64]) -> Customer {
        Customer {
            id: "X".into(),
            name: "X".into(),
            credit_limit_cents: 0,
            invoices,
            payments: cleared
                .iter()
                .enumerate()
                .map(|(n, a)| Payment {
                    id: format!("P{n}"),
                    amount_cents: *a,
                    status: PaymentStatus::Cleared,
                })
                .collect(),
        }
    }

    fn run(c: &Customer, as_of: &str) -> (i64, Option<(String, i64)>) {
        let s = summarise_overdue(c, &parse_iso_date(as_of).unwrap());
        (s.overdue_cents, s.oldest)
    }

    #[test]
    fn c001_oldest_first_at_31_days() {
        assert_eq!(run(&c001(), "2026-12-21"), (250000, Some(("INV-1001".into(), 31))));
    }

    #[test]
    fn c001_at_30_days_is_not_overdue() {
        assert_eq!(run(&c001(), "2026-12-20"), (0, None));
    }

    #[test]
    fn c001_fully_paid_invoice_is_not_overdue() {
        assert_eq!(run(&c001(), "2026-12-11"), (0, None));
    }

    #[test]
    fn tie_on_due_date_allocates_by_id_and_picks_b() {
        let c = cust(
            vec![
                inv("B", 100, "2026-01-01", InvoiceStatus::Open),
                inv("A", 100, "2026-01-01", InvoiceStatus::Open),
            ],
            &[100],
        );
        assert_eq!(run(&c, "2026-12-01"), (100, Some(("B".into(), 334))));
    }

    #[test]
    fn customer_in_credit_has_no_overdue() {
        let c = cust(vec![inv("A", 100, "2026-01-01", InvoiceStatus::Open)], &[500]);
        assert_eq!(run(&c, "2026-12-01"), (0, None));
    }

    #[test]
    fn not_yet_due_is_not_overdue() {
        let c = cust(vec![inv("A", 100, "2026-12-15", InvoiceStatus::Open)], &[]);
        assert_eq!(run(&c, "2026-12-01"), (0, None));
    }

    #[test]
    fn cancelled_invoice_is_ignored() {
        let c = cust(vec![inv("A", 100, "2026-01-01", InvoiceStatus::Cancelled)], &[]);
        assert_eq!(run(&c, "2026-12-01"), (0, None));
    }
}
