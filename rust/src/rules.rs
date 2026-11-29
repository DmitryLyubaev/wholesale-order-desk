use serde::{Deserialize, Serialize};

use crate::money::format_money;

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

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Invoice {
    pub id: String,
    pub amount_cents: i64,
    pub status: InvoiceStatus,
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
}

/// Open invoices minus cleared payments. Cancelled invoices and pending payments are ignored.
pub fn balance_owed_cents(c: &Customer) -> i64 {
    let invoiced: i64 = c
        .invoices
        .iter()
        .filter(|i| i.status == InvoiceStatus::Open)
        .map(|i| i.amount_cents)
        .sum();
    let paid: i64 = c
        .payments
        .iter()
        .filter(|p| p.status == PaymentStatus::Cleared)
        .map(|p| p.amount_cents)
        .sum();
    invoiced - paid
}

/// Sum of payments still pending (informational only).
pub fn pending_payments_cents(c: &Customer) -> i64 {
    c.payments
        .iter()
        .filter(|p| p.status == PaymentStatus::Pending)
        .map(|p| p.amount_cents)
        .sum()
}

/// Approves when the order fits within available credit (limit minus balance owed, unclamped).
pub fn check_credit(c: &Customer, order_total_cents: i64) -> CreditCheckResult {
    let balance = balance_owed_cents(c);
    let pending = pending_payments_cents(c);
    let available = c.credit_limit_cents - balance;
    let approved = order_total_cents <= available;
    let shortfall = if approved {
        0
    } else {
        order_total_cents - available
    };
    let (decision, reason_code, reason_text) = if approved {
        (
            "approve",
            "WITHIN_AVAILABLE_CREDIT",
            format!(
                "Approved: order is within available credit of {}.",
                format_money(available)
            ),
        )
    } else {
        let mut text = format!(
            "Held: order exceeds available credit of {} by {}.",
            format_money(available),
            format_money(shortfall)
        );
        if pending > 0 {
            text.push_str(&format!(
                " {} in pending payments not yet counted.",
                format_money(pending)
            ));
        }
        ("hold", "EXCEEDS_AVAILABLE_CREDIT", text)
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
        reason_text,
        shortfall_cents: shortfall,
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

    #[test]
    fn c001_balance_and_pending() {
        let c = customer("C001");
        assert_eq!(balance_owed_cents(&c), 250000);
        assert_eq!(pending_payments_cents(&c), 70000);
    }

    #[test]
    fn c001_at_limit_is_approved() {
        let r = check_credit(&customer("C001"), 250000);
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
        let r = check_credit(&customer("C001"), 250001);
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
        let r = check_credit(&customer("C006"), 1);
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
        assert_eq!(check_credit(&c, 230000).available_credit_cents, 230000);
    }

    #[test]
    fn result_serializes_exactly_the_eleven_contract_fields() {
        let r = check_credit(&customer("C001"), 250001);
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
        ];
        expected.sort();
        assert_eq!(keys, expected);
        assert_eq!(value["decision"], "hold");
        assert_eq!(value["shortfallCents"], 1);
    }
}
