use serde::{Deserialize, Serialize};

use crate::date::{IsoDate, parse_iso_date};
use crate::money::format_money;
use crate::overdue::summarise_overdue;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum InvoiceStatus {
    Open,
    Cancelled,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum PaymentStatus {
    Cleared,
    Pending,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawInvoice {
    id: String,
    amount_cents: i64,
    status: InvoiceStatus,
    due_date: Option<String>,
}

impl TryFrom<RawInvoice> for Invoice {
    type Error = String;

    fn try_from(raw: RawInvoice) -> Result<Self, String> {
        let due_date = match raw.due_date.as_deref() {
            None => return Err(format!("invoice {} has no dueDate", raw.id)),
            Some(text) => parse_iso_date(text)
                .ok_or_else(|| format!("invoice {} has an invalid dueDate {text:?}", raw.id))?,
        };
        Ok(Invoice {
            id: raw.id,
            amount_cents: raw.amount_cents,
            status: raw.status,
            due_date,
        })
    }
}

#[derive(Debug, Clone, Deserialize)]
#[serde(try_from = "RawInvoice")]
pub struct Invoice {
    pub id: String,
    pub amount_cents: i64,
    pub status: InvoiceStatus,
    pub due_date: IsoDate,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Payment {
    pub id: String,
    pub amount_cents: i64,
    pub status: PaymentStatus,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Customer {
    pub id: String,
    pub name: String,
    pub credit_limit_cents: i64,
    pub invoices: Vec<Invoice>,
    pub payments: Vec<Payment>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CreditCheckResult {
    pub customer_id: String,
    pub customer_name: String,
    pub credit_limit_cents: i64,
    pub balance_owed_cents: i64,
    pub pending_payments_cents: i64,
    pub available_credit_cents: i64,
    pub order_total_cents: i64,
    pub decision: &'static str,
    pub reason_code: &'static str,
    pub reason_text: String,
    pub shortfall_cents: i64,
    pub hold_reasons: Vec<&'static str>,
    pub overdue_cents: i64,
    pub oldest_overdue_invoice_id: Option<String>,
    pub oldest_overdue_days: Option<i64>,
}

/// Open invoices minus cleared payments. Cancelled invoices and pending payments are ignored.
pub fn balance_owed_cents(c: &Customer) -> i64 {
    let invoiced: i64 = c
        .invoices
        .iter()
        .filter(|i| i.status == InvoiceStatus::Open)
        .map(|i| i.amount_cents)
        .sum();
    invoiced - cleared_payments_cents(c)
}

/// Sum of cleared payments: the one place the balance and the overdue allocation both read it from.
pub fn cleared_payments_cents(c: &Customer) -> i64 {
    c.payments
        .iter()
        .filter(|p| p.status == PaymentStatus::Cleared)
        .map(|p| p.amount_cents)
        .sum()
}

/// Sum of payments still pending (informational only).
pub fn pending_payments_cents(c: &Customer) -> i64 {
    c.payments
        .iter()
        .filter(|p| p.status == PaymentStatus::Pending)
        .map(|p| p.amount_cents)
        .sum()
}

/// Holds on an overdue invoice or when the order exceeds available credit
/// (limit minus balance owed, unclamped); otherwise approves.
pub fn check_credit(c: &Customer, order_total_cents: i64, as_of: &IsoDate) -> CreditCheckResult {
    let balance = balance_owed_cents(c);
    let pending = pending_payments_cents(c);
    let available = c.credit_limit_cents - balance;
    let overdue = summarise_overdue(c, as_of);
    let exceeds = order_total_cents > available;
    let shortfall = if exceeds { order_total_cents - available } else { 0 };

    let mut hold_reasons: Vec<&'static str> = Vec::new();
    let mut sentences: Vec<String> = Vec::new();
    if let Some((id, days)) = &overdue.oldest {
        hold_reasons.push("OVERDUE_INVOICE");
        sentences.push(format!(
            "Held: {} overdue; oldest unpaid invoice {} is {} days past due.",
            format_money(overdue.overdue_cents),
            id,
            days
        ));
    }
    if exceeds {
        let (lead, label) = if hold_reasons.is_empty() {
            ("Held: order", "exceeds")
        } else {
            ("It also", "exceeds")
        };
        hold_reasons.push("EXCEEDS_AVAILABLE_CREDIT");
        sentences.push(format!(
            "{lead} {label} available credit of {} by {}.",
            format_money(available),
            format_money(shortfall)
        ));
    }
    let (decision, reason_code) = match hold_reasons.first() {
        Some(first) => ("hold", *first),
        None => {
            sentences.push(format!(
                "Approved: order is within available credit of {}.",
                format_money(available)
            ));
            ("approve", "WITHIN_AVAILABLE_CREDIT")
        }
    };
    if decision == "hold" && pending > 0 {
        sentences.push(format!(
            "{} in pending payments not yet counted.",
            format_money(pending)
        ));
    }
    let overdue_cents = overdue.overdue_cents;
    let (oldest_id, oldest_days) = match overdue.oldest {
        Some((id, days)) => (Some(id), Some(days)),
        None => (None, None),
    };
    CreditCheckResult {
        customer_id: c.id.clone(),
        customer_name: c.name.clone(),
        credit_limit_cents: c.credit_limit_cents,
        balance_owed_cents: balance,
        pending_payments_cents: pending,
        available_credit_cents: available,
        order_total_cents,
        decision,
        reason_code,
        reason_text: sentences.join(" "),
        shortfall_cents: shortfall,
        hold_reasons,
        overdue_cents,
        oldest_overdue_invoice_id: oldest_id,
        oldest_overdue_days: oldest_days,
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    fn customer(id: &str) -> Customer {
        let path = crate::find_default_data_path(Path::new(env!("CARGO_MANIFEST_DIR"))).unwrap();
        crate::load_customers(&path)
            .unwrap()
            .into_iter()
            .find(|c| c.id == id)
            .unwrap()
    }

    fn asof() -> IsoDate {
        crate::parse_iso_date("2026-12-01").unwrap()
    }

    fn at(text: &str) -> IsoDate {
        crate::parse_iso_date(text).unwrap()
    }

    #[test]
    fn cc25_both_reasons() {
        let r = check_credit(&customer("C001"), 300000, &at("2026-12-21"));
        assert_eq!(r.decision, "hold");
        assert_eq!(r.reason_code, "OVERDUE_INVOICE");
        assert_eq!(r.hold_reasons, vec!["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"]);
        assert_eq!(r.overdue_cents, 250000);
        assert_eq!(r.oldest_overdue_invoice_id.as_deref(), Some("INV-1001"));
        assert_eq!(r.oldest_overdue_days, Some(31));
        assert_eq!(r.shortfall_cents, 50000);
        assert_eq!(
            r.reason_text,
            "Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. It also exceeds available credit of $2,500.00 by $500.00. $700.00 in pending payments not yet counted."
        );
    }

    #[test]
    fn cc24_overdue_only() {
        let r = check_credit(&customer("C001"), 100000, &at("2026-12-21"));
        assert_eq!(r.hold_reasons, vec!["OVERDUE_INVOICE"]);
        assert_eq!(r.shortfall_cents, 0);
        assert_eq!(
            r.reason_text,
            "Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. $700.00 in pending payments not yet counted."
        );
    }

    #[test]
    fn cc26_two_overdue_over_limit() {
        let r = check_credit(&customer("C006"), 1, &at("2027-01-15"));
        assert_eq!(r.overdue_cents, 120000);
        assert_eq!(r.oldest_overdue_invoice_id.as_deref(), Some("INV-6001"));
        assert_eq!(r.oldest_overdue_days, Some(64));
        assert_eq!(
            r.reason_text,
            "Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $200.01."
        );
    }

    #[test]
    fn cc27_one_cent_remainder() {
        let r = check_credit(&customer("C007"), 10000, &at("2026-12-01"));
        assert_eq!(r.overdue_cents, 1);
        assert_eq!(r.oldest_overdue_days, Some(61));
        assert_eq!(r.shortfall_cents, 0);
    }

    #[test]
    fn cc22_23_approve_has_empty_reasons_and_null_oldest() {
        let r = check_credit(&customer("C001"), 100000, &at("2026-12-20"));
        assert_eq!(r.decision, "approve");
        assert!(r.hold_reasons.is_empty());
        let v = serde_json::to_value(&r).unwrap();
        assert_eq!(v["holdReasons"], serde_json::json!([]));
        assert!(v["oldestOverdueInvoiceId"].is_null());
        assert!(v["oldestOverdueDays"].is_null());
    }

    #[test]
    fn cleared_total_is_shared() {
        assert_eq!(cleared_payments_cents(&customer("C001")), 150000);
    }

    #[test]
    fn c001_balance_and_pending() {
        let c = customer("C001");
        assert_eq!(balance_owed_cents(&c), 250000);
        assert_eq!(pending_payments_cents(&c), 70000);
    }

    #[test]
    fn c001_at_limit_is_approved() {
        let r = check_credit(&customer("C001"), 250000, &asof());
        assert_eq!(r.decision, "approve");
        assert_eq!(r.reason_code, "WITHIN_AVAILABLE_CREDIT");
        assert_eq!(r.available_credit_cents, 250000);
        assert_eq!(r.shortfall_cents, 0);
        assert_eq!(
            r.reason_text,
            "Approved: order is within available credit of $2,500.00."
        );
    }

    #[test]
    fn c001_one_cent_over_is_held_with_pending_note() {
        let r = check_credit(&customer("C001"), 250001, &asof());
        assert_eq!(r.decision, "hold");
        assert_eq!(r.reason_code, "EXCEEDS_AVAILABLE_CREDIT");
        assert_eq!(r.shortfall_cents, 1);
        assert_eq!(
            r.reason_text,
            "Held: order exceeds available credit of $2,500.00 by $0.01. $700.00 in pending payments not yet counted."
        );
    }

    #[test]
    fn c006_already_over_limit() {
        let r = check_credit(&customer("C006"), 1, &asof());
        assert_eq!(r.decision, "hold");
        assert_eq!(r.balance_owed_cents, 120000);
        assert_eq!(r.available_credit_cents, -20000);
        assert_eq!(r.shortfall_cents, 20001);
        assert_eq!(
            r.reason_text,
            "Held: order exceeds available credit of -$200.00 by $200.01."
        );
    }

    #[test]
    fn c004_in_credit_not_clamped() {
        let c = customer("C004");
        assert_eq!(balance_owed_cents(&c), -30000);
        assert_eq!(check_credit(&c, 230000, &asof()).available_credit_cents, 230000);
    }

    #[test]
    fn result_serializes_exactly_the_fifteen_contract_fields() {
        let r = check_credit(&customer("C001"), 250001, &asof());
        let value = serde_json::to_value(&r).unwrap();
        let mut keys: Vec<&str> = value
            .as_object()
            .unwrap()
            .keys()
            .map(|k| k.as_str())
            .collect();
        keys.sort();
        let mut expected = vec![
            "customerId",
            "customerName",
            "creditLimitCents",
            "balanceOwedCents",
            "pendingPaymentsCents",
            "availableCreditCents",
            "orderTotalCents",
            "decision",
            "reasonCode",
            "reasonText",
            "shortfallCents",
            "holdReasons",
            "overdueCents",
            "oldestOverdueInvoiceId",
            "oldestOverdueDays",
        ];
        expected.sort();
        assert_eq!(keys, expected);
        assert_eq!(value["decision"], "hold");
        assert_eq!(value["shortfallCents"], 1);
    }
}
