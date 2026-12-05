use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use crate::date::{IsoDate, parse_iso_date};
use crate::money::format_money;
use crate::overdue::summarise_overdue;
use crate::pricing::{PricedLine, PricedOrder, Product};
use crate::stock::{StockShortage, allocate, shortages};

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

#[derive(Debug, Clone, PartialEq, Deserialize)]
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
    pub lines: Option<Vec<PricedLine>>,
    pub ship_total_cents: Option<i64>,
    pub back_order_total_cents: Option<i64>,
    pub original_total_cents: Option<i64>,
    pub amendment_delta_cents: Option<i64>,
}

/// What saved orders hold back for a check. Open orders (neither cancelled nor dispatched): this customer's
/// saved totals and every customer's ordered quantities per product. Dispatched orders: this customer's as
/// invoices (due 30 days after dispatch), and every customer's dispatched quantities per product, which have
/// left the warehouse. The default is none, which changes nothing.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct OpenOrders {
    pub credit_cents: i64,
    pub quantities: HashMap<String, u32>,
    pub dispatched_invoices: Vec<Invoice>,
    pub dispatched_quantities: HashMap<String, u32>,
}

/// The customer with the dispatched orders in `open` after the data file's invoices: what the release 1
/// and 2 rules run on in every check that counts `open`.
pub fn with_dispatched_invoices(c: &Customer, open: &OpenOrders) -> Customer {
    let mut combined = c.clone();
    combined.invoices.extend(open.dispatched_invoices.iter().cloned());
    combined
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
/// (limit minus balance owed minus open orders, unclamped); otherwise approves. A typed total has no
/// lines, so open orders count for credit only.
pub fn check_credit(
    c: &Customer,
    order_total_cents: i64,
    as_of: &IsoDate,
    open: &OpenOrders,
) -> CreditCheckResult {
    evaluate(c, order_total_cents, &[], None, false, as_of, open)
}

/// The shared routine: credit and overdue as `check_credit` always did, then stock shortages
/// (empty for a typed total), with the pending sentence closing every hold. With `allow_partial`
/// and priced lines, the shipment amounts are reported, and when the order is split (something
/// ships, something is short) credit is checked against the shipment alone.
fn evaluate(
    data_customer: &Customer,
    order_total_cents: i64,
    short: &[StockShortage],
    lines: Option<&[PricedLine]>,
    allow_partial: bool,
    as_of: &IsoDate,
    open: &OpenOrders,
) -> CreditCheckResult {
    // Every check (typed, priced, amended) ends here, so the dispatched invoices are added here, once.
    let combined = with_dispatched_invoices(data_customer, open);
    let c = &combined;
    let balance = balance_owed_cents(c);
    let pending = pending_payments_cents(c);
    let available = c.credit_limit_cents - balance - open.credit_cents;
    // Every sentence that names the available credit names the open orders behind it too.
    let available_text = if open.credit_cents > 0 {
        format!("{} ({} on open orders)", format_money(available), format_money(open.credit_cents))
    } else {
        format_money(available)
    };
    let overdue = summarise_overdue(c, as_of);
    let priced = lines.unwrap_or(&[]);
    let ship_total_cents: i64 = priced
        .iter()
        .map(|l| i64::from(l.allocated_quantity) * l.unit_price_cents)
        .sum();
    let back_order_total_cents: i64 = priced
        .iter()
        .map(|l| i64::from(l.short_quantity) * l.unit_price_cents)
        .sum();
    let partial = allow_partial
        && priced.iter().any(|l| l.allocated_quantity > 0)
        && priced.iter().any(|l| l.short_quantity > 0);
    let credit_cents = if partial { ship_total_cents } else { order_total_cents };
    let exceeds = credit_cents > available;
    let shortfall = if exceeds { credit_cents - available } else { 0 };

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
        let (lead, label) = if !hold_reasons.is_empty() {
            ("It also", "exceeds")
        } else if partial {
            ("Held: the shipment", "exceeds")
        } else {
            ("Held: order", "exceeds")
        };
        hold_reasons.push("EXCEEDS_AVAILABLE_CREDIT");
        sentences.push(format!(
            "{lead} {label} available credit of {available_text} by {}.",
            format_money(shortfall)
        ));
    }
    if !short.is_empty() && !partial {
        let items: Vec<String> = short
            .iter()
            .map(|s| {
                // The available figure is already net of open orders; say how many they hold.
                let note = match open.quantities.get(&s.product_id) {
                    Some(&held) if held > 0 => format!(", {held} on open orders"),
                    _ => String::new(),
                };
                format!(
                    "{} ({} ordered, {} available{note})",
                    s.product_id, s.ordered_quantity, s.available_quantity
                )
            })
            .collect();
        let lead = if hold_reasons.is_empty() {
            "Held: not enough stock of"
        } else {
            "There is also not enough stock of"
        };
        hold_reasons.push("INSUFFICIENT_STOCK");
        sentences.push(format!("{lead} {}.", items.join(", ")));
    }
    let (decision, reason_code) = match hold_reasons.first() {
        Some(first) => ("hold", *first),
        None => {
            sentences.push(if partial {
                format!(
                    "Approved: ships {} now, within available credit of {available_text}.",
                    format_money(ship_total_cents)
                )
            } else {
                format!("Approved: order is within available credit of {available_text}.")
            });
            ("approve", "WITHIN_AVAILABLE_CREDIT")
        }
    };
    if partial {
        sentences.push(format!("{} on back order.", format_money(back_order_total_cents)));
    }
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
        lines: None,
        ship_total_cents: (allow_partial && lines.is_some()).then_some(ship_total_cents),
        back_order_total_cents: (allow_partial && lines.is_some()).then_some(back_order_total_cents),
        original_total_cents: None,
        amendment_delta_cents: None,
    }
}

/// Checks a priced order and carries the lines along. With `allow_partial` the credit rule is checked
/// against the shipment (what is in stock), not the whole order; the overdue rule is unchanged. Dispatched
/// and open quantities come off the catalogue first (never below 0); the allocation then runs on the net figures.
pub fn check_priced_order(
    c: &Customer,
    products: &[Product],
    order: PricedOrder,
    as_of: &IsoDate,
    allow_partial: bool,
    open: &OpenOrders,
) -> CreditCheckResult {
    let net: Vec<Product> = products
        .iter()
        .map(|p| Product {
            available_quantity: p
                .available_quantity
                .saturating_sub(open.dispatched_quantities.get(&p.id).copied().unwrap_or(0))
                .saturating_sub(open.quantities.get(&p.id).copied().unwrap_or(0)),
            ..p.clone()
        })
        .collect();
    let mut lines = order.lines;
    allocate(&net, &mut lines);
    let short = shortages(&net, &lines);
    let mut result = evaluate(c, order.order_total_cents, &short, Some(&lines), allow_partial, as_of, open);
    result.lines = Some(lines);
    result
}

/// Combined (priced) quantity per product: every line of a product carries the same one.
fn combined_quantities(lines: &[PricedLine]) -> HashMap<&str, u32> {
    lines.iter().map(|l| (l.product_id.as_str(), l.priced_quantity)).collect()
}

/// Checks an amended order against the original it replaces. The priced check decides as usual; the
/// amendment then either reduces the order (approved outright) or adds one closing sentence on the delta.
pub fn check_amended_order(
    c: &Customer,
    products: &[Product],
    order: PricedOrder,
    original: PricedOrder,
    as_of: &IsoDate,
    allow_partial: bool,
    open: &OpenOrders,
) -> CreditCheckResult {
    let mut result = check_priced_order(c, products, order, as_of, allow_partial, open);
    let original_total = original.order_total_cents;
    let delta = result.order_total_cents - original_total;
    result.original_total_cents = Some(original_total);
    result.amendment_delta_cents = Some(delta);

    let amended_qty = combined_quantities(result.lines.as_deref().unwrap_or(&[]));
    let original_qty = combined_quantities(&original.lines);
    let none_increased = amended_qty
        .iter()
        .all(|(id, q)| *q <= original_qty.get(id).copied().unwrap_or(0));
    let some_reduced = original_qty
        .iter()
        .any(|(id, q)| amended_qty.get(id).copied().unwrap_or(0) < *q);
    let reduces = none_increased && some_reduced && result.order_total_cents <= original_total;

    if !reduces {
        let sentence = if delta > 0 {
            format!("The amendment adds {}.", format_money(delta))
        } else if delta < 0 {
            format!("The amendment takes off {}.", format_money(-delta))
        } else {
            "The amendment leaves the total unchanged.".to_string()
        };
        result.reason_text = format!("{} {sentence}", result.reason_text);
        return result;
    }

    let lines = result.lines.as_deref().unwrap_or(&[]);
    let partial = allow_partial
        && lines.iter().any(|l| l.allocated_quantity > 0)
        && lines.iter().any(|l| l.short_quantity > 0);
    let mut text = format!(
        "Approved: the amendment only reduces the order, from {} to {}.",
        format_money(original_total),
        format_money(result.order_total_cents)
    );
    if partial {
        text.push_str(&format!(
            " {} on back order.",
            format_money(result.back_order_total_cents.unwrap_or(0))
        ));
    }
    result.decision = "approve";
    result.reason_code = "AMENDMENT_REDUCES_ORDER";
    result.shortfall_cents = 0;
    result.hold_reasons = Vec::new();
    result.reason_text = text;
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pricing::{OrderLineInput, PriceBreak, Product, price_order};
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
        let r = check_credit(&customer("C001"), 300000, &at("2026-12-21"), &OpenOrders::default());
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
        let r = check_credit(&customer("C001"), 100000, &at("2026-12-21"), &OpenOrders::default());
        assert_eq!(r.hold_reasons, vec!["OVERDUE_INVOICE"]);
        assert_eq!(r.shortfall_cents, 0);
        assert_eq!(
            r.reason_text,
            "Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. $700.00 in pending payments not yet counted."
        );
    }

    #[test]
    fn cc26_two_overdue_over_limit() {
        let r = check_credit(&customer("C006"), 1, &at("2027-01-15"), &OpenOrders::default());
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
        let r = check_credit(&customer("C007"), 10000, &at("2026-12-01"), &OpenOrders::default());
        assert_eq!(r.overdue_cents, 1);
        assert_eq!(r.oldest_overdue_days, Some(61));
        assert_eq!(r.shortfall_cents, 0);
    }

    #[test]
    fn cc22_23_approve_has_empty_reasons_and_null_oldest() {
        let r = check_credit(&customer("C001"), 100000, &at("2026-12-20"), &OpenOrders::default());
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
        let r = check_credit(&customer("C001"), 250000, &asof(), &OpenOrders::default());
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
        let r = check_credit(&customer("C001"), 250001, &asof(), &OpenOrders::default());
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
        let r = check_credit(&customer("C006"), 1, &asof(), &OpenOrders::default());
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
        assert_eq!(check_credit(&c, 230000, &asof(), &OpenOrders::default()).available_credit_cents, 230000);
    }

    #[test]
    fn result_serializes_exactly_the_twenty_contract_fields() {
        let r = check_credit(&customer("C001"), 250001, &asof(), &OpenOrders::default());
        let value = serde_json::to_value(&r).unwrap();
        assert_eq!(value.as_object().unwrap().len(), 20);
        let text = serde_json::to_string(&r).unwrap();
        let mut from = 0;
        for key in [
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
            "lines",
            "shipTotalCents",
            "backOrderTotalCents",
            "originalTotalCents",
            "amendmentDeltaCents",
        ] {
            let at = text[from..]
                .find(&format!("\"{key}\":"))
                .unwrap_or_else(|| panic!("{key} out of order: {text}"));
            from += at;
        }
        assert_eq!(value["decision"], "hold");
        assert_eq!(value["shortfallCents"], 1);
        assert!(value["lines"].is_null());
        assert!(value["shipTotalCents"].is_null());
        assert!(value["backOrderTotalCents"].is_null());
        assert!(value["originalTotalCents"].is_null());
        assert!(value["amendmentDeltaCents"].is_null());
        assert!(text.ends_with(
            r#""lines":null,"shipTotalCents":null,"backOrderTotalCents":null,"originalTotalCents":null,"amendmentDeltaCents":null}"#
        ));
    }

    #[test]
    fn typed_total_result_has_no_lines_or_partial_amounts() {
        let r = check_credit(&customer("C001"), 250000, &asof(), &OpenOrders::default());
        assert!(r.lines.is_none());
        assert_eq!(r.ship_total_cents, None);
        assert_eq!(r.back_order_total_cents, None);
        assert_eq!((r.original_total_cents, r.amendment_delta_cents), (None, None));
    }

    #[test]
    fn shared_partial_table() {
        const T: &str = "Approved: ships $540.00 now, within available credit of $3,000.00.";
        let approve_t = format!("{T} $9.00 on back order.");
        let approve_u = format!("{T} $3,600.00 on back order.");
        let none: Vec<&str> = vec![];
        #[allow(clippy::type_complexity)]
        let cases: Vec<(&str, &str, Vec<(&str, &str)>, bool, Option<(i64, i64)>, &str, Vec<&str>, i64, String)> = vec![
            ("C002", "2026-12-01", vec![("P001", "61")], true, Some((54000, 900)), "approve", none.clone(), 0, approve_t),
            (
                "C002", "2026-12-01", vec![("P001", "60")], true, Some((54000, 0)), "approve", none.clone(), 0,
                "Approved: order is within available credit of $3,000.00.".into(),
            ),
            (
                "C002", "2026-12-01", vec![("P006", "2"), ("P001", "60")], true, Some((54000, 360000)),
                "approve", none, 0, approve_u,
            ),
            (
                "C002", "2026-12-01", vec![("P006", "2"), ("P001", "60")], false, None, "hold",
                vec!["EXCEEDS_AVAILABLE_CREDIT", "INSUFFICIENT_STOCK"], 114000,
                "Held: order exceeds available credit of $3,000.00 by $1,140.00. There is also not enough stock of P006 (2 ordered, 0 available).".into(),
            ),
            (
                "C002", "2026-12-01", vec![("P004", "6")], true, Some((920000, 460000)), "hold",
                vec!["EXCEEDS_AVAILABLE_CREDIT"], 620000,
                "Held: the shipment exceeds available credit of $3,000.00 by $6,200.00. $4,600.00 on back order.".into(),
            ),
            (
                "C002", "2026-12-01", vec![("P006", "1")], true, Some((0, 180000)), "hold",
                vec!["INSUFFICIENT_STOCK"], 0,
                "Held: not enough stock of P006 (1 ordered, 0 available).".into(),
            ),
            (
                "C006", "2027-01-15", vec![("P001", "61")], true, Some((54000, 900)), "hold",
                vec!["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"], 74000,
                "Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $740.00. $9.00 on back order.".into(),
            ),
            (
                "C001", "2026-12-01", vec![("P004", "6")], true, Some((920000, 460000)), "hold",
                vec!["EXCEEDS_AVAILABLE_CREDIT"], 670000,
                "Held: the shipment exceeds available credit of $2,500.00 by $6,700.00. $4,600.00 on back order. $700.00 in pending payments not yet counted.".into(),
            ),
        ];
        for (n, (customer_id, as_of, lines, allow, amounts, decision, reasons, shortfall, text)) in
            cases.into_iter().enumerate()
        {
            let products = stock_catalogue();
            let inputs: Vec<OrderLineInput> = lines
                .iter()
                .map(|(p, q)| OrderLineInput { product_id: (*p).into(), quantity: (*q).into() })
                .collect();
            let priced = price_order(&products, &inputs).unwrap();
            let r = check_priced_order(&customer(customer_id), &products, priced, &at(as_of), allow, &OpenOrders::default());
            assert_eq!(r.decision, decision, "row {n}");
            assert_eq!(r.hold_reasons, reasons, "row {n}");
            assert_eq!(r.shortfall_cents, shortfall, "row {n}");
            assert_eq!(r.reason_text, text, "row {n}");
            assert_eq!((r.ship_total_cents, r.back_order_total_cents), match amounts {
                Some((s, b)) => (Some(s), Some(b)),
                None => (None, None),
            }, "row {n}");
        }
    }

    #[test]
    fn partial_overdue_hold_when_the_shipment_fits() {
        let products = stock_catalogue();
        let line = |p: &str, q: &str| OrderLineInput { product_id: p.into(), quantity: q.into() };
        let priced = price_order(&products, &[line("P001", "61")]).unwrap();
        let r = check_priced_order(&customer("C001"), &products, priced, &at("2026-12-21"), true, &OpenOrders::default());
        assert_eq!(r.decision, "hold");
        assert_eq!(r.reason_code, "OVERDUE_INVOICE");
        assert_eq!(r.hold_reasons, vec!["OVERDUE_INVOICE"]);
        assert_eq!(r.shortfall_cents, 0);
        assert_eq!(r.ship_total_cents, Some(54000));
        assert_eq!(r.back_order_total_cents, Some(900));
        assert_eq!(
            r.reason_text,
            "Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. $9.00 on back order. $700.00 in pending payments not yet counted."
        );
    }

    #[test]
    fn partial_off_is_release_four_for_a_mixed_order() {
        let products = stock_catalogue();
        let line = |p: &str, q: &str| OrderLineInput { product_id: p.into(), quantity: q.into() };
        let priced = price_order(&products, &[line("P001", "61")]).unwrap();
        let r = check_priced_order(&customer("C002"), &products, priced, &asof(), false, &OpenOrders::default());
        assert_eq!(r.reason_text, "Held: not enough stock of P001 (61 ordered, 60 available).");
        assert_eq!((r.ship_total_cents, r.back_order_total_cents), (None, None));
    }

    fn cc48_catalogue() -> Vec<Product> {
        let pb = |min_quantity, unit_price_cents| PriceBreak { min_quantity, unit_price_cents };
        let p = |id: &str, name: &str, breaks| Product { id: id.into(), name: name.into(), available_quantity: 9999, breaks };
        vec![
            p("P002", "Basmati rice, 10 kg sack", vec![pb(1, 2850), pb(5, 2700), pb(25, 2000)]),
            p("P003", "Paper napkins, case of 2000", vec![pb(1, 1999)]),
            p("P004", "Cool-room shelving unit", vec![pb(1, 250000), pb(5, 230000)]),
        ]
    }

    #[test]
    fn cc48_lines_push_over_available() {
        let c002 = Customer {
            id: "C002".into(),
            name: "Ridgeway Catering".into(),
            credit_limit_cents: 300000,
            invoices: vec![],
            payments: vec![],
        };
        let line = |p: &str, q: &str| OrderLineInput { product_id: p.into(), quantity: q.into() };
        let priced =
            price_order(&cc48_catalogue(), &[line("P004", "1"), line("P002", "25"), line("P003", "1")])
                .unwrap();
        let r = check_priced_order(&c002, &cc48_catalogue(), priced, &asof(), false, &OpenOrders::default());
        assert_eq!(r.order_total_cents, 301999);
        assert_eq!(r.decision, "hold");
        assert_eq!(r.reason_code, "EXCEEDS_AVAILABLE_CREDIT");
        assert_eq!(r.shortfall_cents, 1999);
        assert_eq!(r.reason_text, "Held: order exceeds available credit of $3,000.00 by $19.99.");
        let lines = r.lines.as_ref().unwrap();
        let totals: Vec<i64> = lines.iter().map(|l| l.line_total_cents).collect();
        assert_eq!(totals, vec![250000, 50000, 1999]);
        let value = serde_json::to_value(&r).unwrap();
        assert_eq!(value.as_object().unwrap().len(), 20);
        assert_eq!(value["lines"].as_array().unwrap().len(), 3);
    }

    #[test]
    fn priced_line_serializes_exactly_nine_keys_in_order() {
        let line = PricedLine {
            product_id: "P001".into(),
            product_name: "Tomatoes".into(),
            quantity: 6,
            priced_quantity: 12,
            unit_price_cents: 1050,
            break_min_quantity: 10,
            line_total_cents: 6300,
            allocated_quantity: 6,
            short_quantity: 0,
        };
        let value = serde_json::to_value(&line).unwrap();
        assert_eq!(value.as_object().unwrap().len(), 9);
        let text = serde_json::to_string(&line).unwrap();
        let mut from = 0;
        for key in [
            "productId",
            "productName",
            "quantity",
            "pricedQuantity",
            "unitPriceCents",
            "breakMinQuantity",
            "lineTotalCents",
            "allocatedQuantity",
            "shortQuantity",
        ] {
            let at = text[from..].find(&format!("\"{key}\":")).unwrap_or_else(|| panic!("{key} out of order: {text}"));
            from += at;
        }
        assert_eq!(value["quantity"], 6);
        assert_eq!(value["pricedQuantity"], 12);
    }

    fn stock_catalogue() -> Vec<Product> {
        let pb = |min_quantity, unit_price_cents| PriceBreak { min_quantity, unit_price_cents };
        let p = |id: &str, name: &str, available, breaks| Product {
            id: id.into(),
            name: name.into(),
            available_quantity: available,
            breaks,
        };
        vec![
            p("P001", "Crushed tomatoes, carton of 12", 60, vec![pb(1, 1200), pb(10, 1050), pb(50, 900)]),
            p("P002", "Basmati rice, 10 kg sack", 30, vec![pb(1, 2850), pb(5, 2700), pb(25, 2000)]),
            p("P003", "Paper napkins, case of 2000", 9999, vec![pb(1, 1999)]),
            p("P004", "Cool-room shelving unit", 4, vec![pb(1, 250000), pb(5, 230000)]),
            p("P005", "Walk-in cool room, prefabricated", 9999, vec![pb(1, 500000)]),
            p("P006", "Commercial ice machine", 0, vec![pb(1, 180000)]),
        ]
    }

    fn priced_check(customer_id: &str, as_of: &str, product: &str, quantity: &str) -> CreditCheckResult {
        let products = stock_catalogue();
        let input = OrderLineInput { product_id: product.into(), quantity: quantity.into() };
        let priced = price_order(&products, &[input]).unwrap();
        check_priced_order(&customer(customer_id), &products, priced, &at(as_of), false, &OpenOrders::default())
    }

    #[test]
    fn shared_text_table() {
        let all = vec!["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT", "INSUFFICIENT_STOCK"];
        let cases: Vec<(&str, &str, &str, &str, Vec<&str>, &str)> = vec![
            (
                "C002", "2026-12-01", "P001", "61",
                vec!["INSUFFICIENT_STOCK"],
                "Held: not enough stock of P001 (61 ordered, 60 available).",
            ),
            (
                "C002", "2026-12-01", "P004", "6",
                vec!["EXCEEDS_AVAILABLE_CREDIT", "INSUFFICIENT_STOCK"],
                "Held: order exceeds available credit of $3,000.00 by $10,800.00. There is also not enough stock of P004 (6 ordered, 4 available).",
            ),
            (
                "C006", "2027-01-15", "P006", "1",
                all,
                "Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $2,000.00. There is also not enough stock of P006 (1 ordered, 0 available).",
            ),
            (
                "C001", "2026-12-01", "P006", "1",
                vec!["INSUFFICIENT_STOCK"],
                "Held: not enough stock of P006 (1 ordered, 0 available). $700.00 in pending payments not yet counted.",
            ),
        ];
        for (customer_id, as_of, product, quantity, reasons, text) in cases {
            let r = priced_check(customer_id, as_of, product, quantity);
            assert_eq!(r.decision, "hold", "{customer_id}");
            assert_eq!(r.hold_reasons, reasons, "{customer_id}");
            assert_eq!(r.reason_text, text, "{customer_id}");
        }
    }

    #[test]
    fn stock_only_hold_has_no_credit_shortfall() {
        let r = priced_check("C001", "2026-12-01", "P006", "1");
        assert_eq!(r.shortfall_cents, 0);
        assert_eq!(r.reason_code, "INSUFFICIENT_STOCK");
        let lines = r.lines.unwrap();
        assert_eq!((lines[0].allocated_quantity, lines[0].short_quantity), (0, 1));
    }

    #[test]
    fn stock_items_follow_each_products_first_line() {
        let products = stock_catalogue();
        let line = |p: &str, q: &str| OrderLineInput { product_id: p.into(), quantity: q.into() };
        let priced =
            price_order(&products, &[line("P006", "1"), line("P001", "61"), line("P006", "1")]).unwrap();
        let r = check_priced_order(&customer("C002"), &products, priced, &asof(), false, &OpenOrders::default());
        assert!(
            r.reason_text.ends_with(
                "not enough stock of P006 (2 ordered, 0 available), P001 (61 ordered, 60 available)."
            ),
            "{}",
            r.reason_text
        );
    }

    fn amend(
        customer_id: &str,
        as_of: &str,
        original: &[(&str, &str)],
        amended: &[(&str, &str)],
        allow_partial: bool,
    ) -> CreditCheckResult {
        let products = stock_catalogue();
        let price = |lines: &[(&str, &str)]| {
            let inputs: Vec<OrderLineInput> = lines
                .iter()
                .map(|(p, q)| OrderLineInput { product_id: (*p).into(), quantity: (*q).into() })
                .collect();
            price_order(&products, &inputs).unwrap()
        };
        check_amended_order(
            &customer(customer_id),
            &products,
            price(amended),
            price(original),
            &at(as_of),
            allow_partial,
            &OpenOrders::default(),
        )
    }

    #[test]
    fn shared_amendment_table() {
        const DAY: &str = "2026-12-01";
        const OVERDUE: &str = "2027-01-15";
        let none: Vec<&str> = vec![];
        let reduces = |from: &str, to: &str| format!("Approved: the amendment only reduces the order, from {from} to {to}.");
        let within = |tail: &str| format!("Approved: order is within available credit of $3,000.00. {tail}");
        #[allow(clippy::type_complexity)]
        let cases: Vec<(&str, &str, Vec<(&str, &str)>, Vec<(&str, &str)>, bool, i64, i64, &str, &str, Vec<&str>, i64, String)> = vec![
            ("C002", DAY, vec![("P001", "30")], vec![("P001", "20")], false, 31500, -10500, "approve", "AMENDMENT_REDUCES_ORDER", none.clone(), 0, reduces("$315.00", "$210.00")),
            ("C002", DAY, vec![("P001", "20")], vec![("P001", "30")], false, 21000, 10500, "approve", "WITHIN_AVAILABLE_CREDIT", none.clone(), 0, within("The amendment adds $105.00.")),
            ("C002", DAY, vec![("P001", "55")], vec![("P001", "48")], false, 49500, 900, "approve", "WITHIN_AVAILABLE_CREDIT", none.clone(), 0, within("The amendment adds $9.00.")),
            (
                "C002", DAY, vec![("P005", "1"), ("P002", "26")], vec![("P005", "1"), ("P002", "24")], false, 552000, 12800,
                "hold", "EXCEEDS_AVAILABLE_CREDIT", vec!["EXCEEDS_AVAILABLE_CREDIT"], 264800,
                "Held: order exceeds available credit of $3,000.00 by $2,648.00. The amendment adds $128.00.".into(),
            ),
            ("C002", DAY, vec![("P005", "2")], vec![("P005", "1")], false, 1000000, -500000, "approve", "AMENDMENT_REDUCES_ORDER", none.clone(), 0, reduces("$10,000.00", "$5,000.00")),
            ("C006", OVERDUE, vec![("P001", "30")], vec![("P001", "20")], false, 31500, -10500, "approve", "AMENDMENT_REDUCES_ORDER", none.clone(), 0, reduces("$315.00", "$210.00")),
            (
                "C006", OVERDUE, vec![("P001", "20")], vec![("P001", "30")], false, 21000, 10500,
                "hold", "OVERDUE_INVOICE", vec!["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"], 51500,
                "Held: $1,200.00 overdue; oldest unpaid invoice INV-6001 is 64 days past due. It also exceeds available credit of -$200.00 by $515.00. The amendment adds $105.00.".into(),
            ),
            ("C002", DAY, vec![("P002", "4")], vec![("P003", "3")], false, 11400, -5403, "approve", "WITHIN_AVAILABLE_CREDIT", none.clone(), 0, within("The amendment takes off $54.03.")),
            ("C002", DAY, vec![("P001", "20")], vec![("P001", "20")], false, 21000, 0, "approve", "WITHIN_AVAILABLE_CREDIT", none.clone(), 0, within("The amendment leaves the total unchanged.")),
            ("C002", DAY, vec![("P001", "20"), ("P003", "5")], vec![("P001", "20")], false, 30995, -9995, "approve", "AMENDMENT_REDUCES_ORDER", none.clone(), 0, reduces("$309.95", "$210.00")),
            ("C002", DAY, vec![("P001", "16"), ("P001", "14")], vec![("P001", "27")], false, 31500, -3150, "approve", "AMENDMENT_REDUCES_ORDER", none.clone(), 0, reduces("$315.00", "$283.50")),
            (
                "C002", DAY, vec![("P001", "70")], vec![("P001", "61")], true, 63000, -8100, "approve", "AMENDMENT_REDUCES_ORDER", none.clone(), 0,
                format!("{} $9.00 on back order.", reduces("$630.00", "$549.00")),
            ),
            ("C002", DAY, vec![("P001", "70")], vec![("P001", "61")], false, 63000, -8100, "approve", "AMENDMENT_REDUCES_ORDER", none.clone(), 0, reduces("$630.00", "$549.00")),
            ("C002", DAY, vec![("P001", "30")], vec![("P001", "12"), ("P001", "8")], false, 31500, -10500, "approve", "AMENDMENT_REDUCES_ORDER", none.clone(), 0, reduces("$315.00", "$210.00")),
            (
                "C001", DAY, vec![("P005", "1")], vec![("P005", "1"), ("P003", "5")], false, 500000, 9995,
                "hold", "EXCEEDS_AVAILABLE_CREDIT", vec!["EXCEEDS_AVAILABLE_CREDIT"], 259995,
                "Held: order exceeds available credit of $2,500.00 by $2,599.95. $700.00 in pending payments not yet counted. The amendment adds $99.95.".into(),
            ),
            ("C001", DAY, vec![("P005", "2")], vec![("P005", "1")], false, 1000000, -500000, "approve", "AMENDMENT_REDUCES_ORDER", none, 0, reduces("$10,000.00", "$5,000.00")),
        ];
        for (n, (customer_id, as_of, original, amended, partial, orig, delta, decision, code, reasons, shortfall, text)) in
            cases.into_iter().enumerate()
        {
            let row = n + 1;
            let r = amend(customer_id, as_of, &original, &amended, partial);
            assert_eq!(r.original_total_cents, Some(orig), "row {row}");
            assert_eq!(r.amendment_delta_cents, Some(delta), "row {row}");
            assert_eq!(r.decision, decision, "row {row}");
            assert_eq!(r.reason_code, code, "row {row}");
            assert_eq!(r.hold_reasons, reasons, "row {row}");
            assert_eq!(r.shortfall_cents, shortfall, "row {row}");
            assert_eq!(r.reason_text, text, "row {row}");
        }
    }

    #[test]
    fn amendment_that_reduces_keeps_the_priced_checks_other_fields() {
        let r = amend("C006", "2027-01-15", &[("P001", "30")], &[("P001", "20")], false);
        assert_eq!(r.overdue_cents, 120000);
        assert_eq!(r.oldest_overdue_invoice_id.as_deref(), Some("INV-6001"));
        assert_eq!(r.oldest_overdue_days, Some(64));

        let r = amend("C002", "2026-12-01", &[("P001", "70")], &[("P001", "61")], true);
        assert_eq!((r.ship_total_cents, r.back_order_total_cents), (Some(54000), Some(900)));
        let r = amend("C002", "2026-12-01", &[("P001", "70")], &[("P001", "61")], false);
        assert_eq!((r.ship_total_cents, r.back_order_total_cents), (None, None));
        let lines = r.lines.unwrap();
        assert_eq!((lines[0].allocated_quantity, lines[0].short_quantity), (60, 1));
    }

    #[test]
    fn plain_priced_check_has_no_amendment_amounts() {
        let r = priced_check("C002", "2026-12-01", "P001", "20");
        assert_eq!((r.original_total_cents, r.amendment_delta_cents), (None, None));
    }

    #[test]
    fn typed_total_never_gets_insufficient_stock() {
        let r = check_credit(&customer("C002"), 100, &asof(), &OpenOrders::default());
        assert!(!r.hold_reasons.contains(&"INSUFFICIENT_STOCK"));
    }

    // ---- open orders (release 8), on the real data as of 2026-12-01 ----

    fn spec(file: &str) -> serde_json::Value {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("..").join("spec").join(file);
        serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
    }

    /// The expected body of a case in spec/credit-check-cases.json.
    fn case_body(id: &str) -> serde_json::Value {
        let cases = spec("credit-check-cases.json");
        let found = cases["cases"].as_array().unwrap().iter().find(|c| c["id"] == id).unwrap();
        found["expect"]["body"].clone()
    }

    /// The expected body of step `step` (counted from 1) of a scenario in spec/order-scenarios.json.
    fn scenario_body(id: &str, step: usize) -> serde_json::Value {
        let scenarios = spec("order-scenarios.json");
        let found = scenarios["scenarios"].as_array().unwrap().iter().find(|s| s["id"] == id).unwrap();
        found["steps"][step - 1]["expect"]["body"].clone()
    }

    fn real_products() -> Vec<Product> {
        let path = crate::find_default_data_path(Path::new(env!("CARGO_MANIFEST_DIR"))).unwrap();
        crate::load_products(&path.with_file_name("products.json")).unwrap()
    }

    fn real_priced(lines: &[(&str, &str)]) -> PricedOrder {
        let inputs: Vec<OrderLineInput> = lines
            .iter()
            .map(|(p, q)| OrderLineInput { product_id: (*p).into(), quantity: (*q).into() })
            .collect();
        price_order(&real_products(), &inputs).unwrap()
    }

    fn open(credit_cents: i64, held: &[(&str, u32)]) -> OpenOrders {
        OpenOrders {
            credit_cents,
            quantities: held.iter().map(|(p, q)| ((*p).to_string(), *q)).collect(),
            ..OpenOrders::default()
        }
    }

    /// C002's OS-31: ORD-1 (`cents`, `p001` of P001) dispatched, due `due`.
    fn dispatched(due: &str, cents: i64, p001: u32) -> OpenOrders {
        OpenOrders {
            dispatched_invoices: vec![Invoice {
                id: "ORD-1".into(),
                amount_cents: cents,
                status: InvoiceStatus::Open,
                due_date: at(due),
            }],
            dispatched_quantities: [("P001".to_string(), p001)].into_iter().collect(),
            ..OpenOrders::default()
        }
    }

    #[test]
    fn dispatched_invoice_joins_the_balance() {
        let r = check_credit(&customer("C002"), 280000, &asof(), &dispatched("2026-12-31", 21000, 20));
        assert_eq!(r.balance_owed_cents, 21000);
        assert_eq!(r.available_credit_cents, 279000);
        assert_eq!(r.shortfall_cents, 1000);
        assert_eq!(r.reason_text, "Held: order exceeds available credit of $2,790.00 by $10.00.");
    }

    #[test]
    fn with_dispatched_invoices_appends_after_the_data_file_invoices() {
        let c = customer("C004");
        let open = dispatched("2026-12-31", 21000, 20);
        let combined = with_dispatched_invoices(&c, &open);
        let ids: Vec<&str> = combined.invoices.iter().map(|i| i.id.as_str()).collect();
        let mut expected: Vec<&str> = c.invoices.iter().map(|i| i.id.as_str()).collect();
        expected.push("ORD-1");
        assert_eq!(ids, expected);
        assert_eq!(with_dispatched_invoices(&c, &OpenOrders::default()).invoices.len(), c.invoices.len());
    }

    #[test]
    fn dispatched_invoice_falls_overdue_at_31_days() {
        let open = dispatched("2026-12-31", 21000, 20);
        let on_time = check_credit(&customer("C002"), 10000, &at("2027-01-30"), &open);
        assert_eq!(on_time.decision, "approve");
        assert_eq!(on_time.overdue_cents, 0);
        assert_eq!(on_time.reason_text, "Approved: order is within available credit of $2,790.00.");
        let late = check_credit(&customer("C002"), 10000, &at("2027-01-31"), &open);
        assert_eq!(late.decision, "hold");
        assert_eq!(late.reason_code, "OVERDUE_INVOICE");
        assert_eq!(late.overdue_cents, 21000);
        assert_eq!(late.oldest_overdue_invoice_id.as_deref(), Some("ORD-1"));
        assert_eq!(late.oldest_overdue_days, Some(31));
        assert_eq!(late.reason_text, "Held: $210.00 overdue; oldest unpaid invoice ORD-1 is 31 days past due.");
    }

    #[test]
    fn a_check_before_the_dispatch_still_counts_the_invoice() {
        let r = check_credit(&customer("C002"), 10000, &at("2026-11-20"), &dispatched("2026-12-31", 21000, 20));
        assert_eq!(r.balance_owed_cents, 21000);
        assert_eq!(r.overdue_cents, 0);
        assert_eq!(r.decision, "approve");
    }

    #[test]
    fn dispatched_invoices_are_paid_oldest_first_os34() {
        // C004's cleared $800.00: INV-4001 (older) absorbs $500.00, ORD-1 the other $300.00.
        let r = check_credit(&customer("C004"), 10000, &at("2027-01-31"), &dispatched("2026-12-31", 42000, 40));
        assert_eq!(r.balance_owed_cents, 12000);
        assert_eq!(r.available_credit_cents, 188000);
        assert_eq!(r.overdue_cents, 12000);
        assert_eq!(r.oldest_overdue_invoice_id.as_deref(), Some("ORD-1"));
        assert_eq!(r.oldest_overdue_days, Some(31));
        assert_eq!(r.reason_text, "Held: $120.00 overdue; oldest unpaid invoice ORD-1 is 31 days past due.");
    }

    #[test]
    fn the_invoice_is_counted_once_in_typed_priced_and_amended_checks() {
        let c = customer("C002");
        let products = real_products();
        let open = dispatched("2026-12-31", 21000, 20);
        let typed = check_credit(&c, 10500, &asof(), &open);
        let plain = check_priced_order(&c, &products, real_priced(&[("P001", "10")]), &asof(), false, &open);
        let amended = check_amended_order(
            &c,
            &products,
            real_priced(&[("P001", "10")]),
            real_priced(&[("P001", "20")]),
            &asof(),
            false,
            &open,
        );
        for r in [&typed, &plain, &amended] {
            assert_eq!(r.balance_owed_cents, 21000);
            assert_eq!(r.available_credit_cents, 279000);
        }
        assert_eq!(amended.reason_text, "Approved: the amendment only reduces the order, from $210.00 to $105.00.");
    }

    #[test]
    fn dispatched_quantities_leave_the_stock_without_an_open_orders_note() {
        let r = check_priced_order(
            &customer("C002"),
            &real_products(),
            real_priced(&[("P001", "21")]),
            &asof(),
            false,
            &dispatched("2026-12-31", 42000, 40),
        );
        assert_eq!(r.reason_text, "Held: not enough stock of P001 (21 ordered, 20 available).");
        let lines = r.lines.as_ref().unwrap();
        assert_eq!((lines[0].allocated_quantity, lines[0].short_quantity), (20, 1));
    }

    #[test]
    fn dispatched_and_open_quantities_both_come_off_and_never_below_zero() {
        let open = OpenOrders {
            quantities: [("P001".to_string(), 30)].into_iter().collect(),
            dispatched_quantities: [("P001".to_string(), 40)].into_iter().collect(),
            ..OpenOrders::default()
        };
        let r = check_priced_order(&customer("C002"), &real_products(), real_priced(&[("P001", "11")]), &asof(), false, &open);
        assert_eq!(r.reason_text, "Held: not enough stock of P001 (11 ordered, 0 available, 30 on open orders).");
    }

    #[test]
    fn no_open_orders_gives_cc01() {
        let r = check_credit(&customer("C001"), 100000, &asof(), &OpenOrders::default());
        assert_eq!(serde_json::to_value(&r).unwrap(), case_body("CC-01"));
    }

    #[test]
    fn no_open_orders_gives_cc79() {
        let priced = real_priced(&[("P006", "2"), ("P001", "60")]);
        let r = check_priced_order(&customer("C002"), &real_products(), priced, &asof(), true, &OpenOrders::default());
        assert_eq!(serde_json::to_value(&r).unwrap(), case_body("CC-79"));
    }

    #[test]
    fn typed_check_counts_open_credit_os13() {
        // OS-13.2: order 1 (P001 x 20, $210.00) is open; a typed total has no lines, so only the credit counts.
        let r = check_credit(&customer("C002"), 280000, &asof(), &open(21000, &[("P001", 20)]));
        assert_eq!(r.shortfall_cents, 1000);
        assert_eq!(serde_json::to_value(&r).unwrap(), scenario_body("OS-13", 2));
    }

    #[test]
    fn open_quantity_holds_back_stock_os15() {
        // OS-15.2: order 1 (P001 x 40, $420.00) is open; P001 has 60 in the catalogue.
        let r = check_priced_order(
            &customer("C002"),
            &real_products(),
            real_priced(&[("P001", "21")]),
            &asof(),
            false,
            &open(42000, &[("P001", 40)]),
        );
        let lines = r.lines.as_ref().unwrap();
        assert_eq!((lines[0].allocated_quantity, lines[0].short_quantity), (20, 1));
        assert_eq!(r.reason_text, "Held: not enough stock of P001 (21 ordered, 20 available, 40 on open orders).");
        assert_eq!(serde_json::to_value(&r).unwrap(), scenario_body("OS-15", 2)["result"]);
    }

    #[test]
    fn nothing_left_after_a_back_order_os22() {
        // OS-22.2: order 1 (P001 x 61, $549.00, one on back order) is open; 61 is more than the catalogue's 60.
        let r = check_priced_order(
            &customer("C002"),
            &real_products(),
            real_priced(&[("P001", "1")]),
            &asof(),
            false,
            &open(54900, &[("P001", 61)]),
        );
        assert_eq!(r.available_credit_cents, 245100);
        let lines = r.lines.as_ref().unwrap();
        assert_eq!((lines[0].allocated_quantity, lines[0].short_quantity), (0, 1));
        assert_eq!(r.reason_text, "Held: not enough stock of P001 (1 ordered, 0 available, 61 on open orders).");
        assert_eq!(serde_json::to_value(&r).unwrap(), scenario_body("OS-22", 2));
    }

    #[test]
    fn only_a_product_with_an_open_quantity_gets_the_note() {
        let r = check_priced_order(
            &customer("C002"),
            &real_products(),
            real_priced(&[("P001", "21"), ("P006", "1")]),
            &asof(),
            false,
            &open(0, &[("P001", 40)]),
        );
        assert_eq!(
            r.reason_text,
            "Held: not enough stock of P001 (21 ordered, 20 available, 40 on open orders), P006 (1 ordered, 0 available)."
        );
    }

    #[test]
    fn negative_available_credit_is_formatted() {
        let r = check_credit(&customer("C002"), 10000, &asof(), &open(310000, &[]));
        assert_eq!(r.available_credit_cents, -10000);
        assert_eq!(r.shortfall_cents, 20000);
        assert_eq!(
            r.reason_text,
            "Held: order exceeds available credit of -$100.00 ($3,100.00 on open orders) by $200.00."
        );
    }

    #[test]
    fn partial_approve_names_open_credit() {
        let priced = real_priced(&[("P006", "2"), ("P001", "60")]);
        let r = check_priced_order(&customer("C002"), &real_products(), priced, &asof(), true, &open(10000, &[]));
        assert_eq!(r.available_credit_cents, 290000);
        assert_eq!(
            r.reason_text,
            "Approved: ships $540.00 now, within available credit of $2,900.00 ($100.00 on open orders). $3,600.00 on back order."
        );
    }

    #[test]
    fn shipment_exceeds_names_open_credit() {
        let priced = real_priced(&[("P006", "2"), ("P001", "60")]);
        let r = check_priced_order(&customer("C002"), &real_products(), priced, &asof(), true, &open(250000, &[]));
        assert_eq!(
            r.reason_text,
            "Held: the shipment exceeds available credit of $500.00 ($2,500.00 on open orders) by $40.00. $3,600.00 on back order."
        );
    }

    #[test]
    fn overdue_also_exceeds_names_open_credit() {
        let r = check_credit(&customer("C001"), 100000, &at("2026-12-21"), &open(200000, &[]));
        assert_eq!(r.available_credit_cents, 50000);
        assert_eq!(
            r.reason_text,
            "Held: $2,500.00 overdue; oldest unpaid invoice INV-1001 is 31 days past due. It also exceeds available credit of $500.00 ($2,000.00 on open orders) by $500.00. $700.00 in pending payments not yet counted."
        );
    }

    #[test]
    fn amendment_counts_open_orders() {
        let r = check_amended_order(
            &customer("C002"),
            &real_products(),
            real_priced(&[("P001", "21")]),
            real_priced(&[("P001", "20")]),
            &asof(),
            false,
            &open(21000, &[]),
        );
        assert_eq!(
            r.reason_text,
            "Approved: order is within available credit of $2,790.00 ($210.00 on open orders). The amendment adds $10.50."
        );
    }
}
