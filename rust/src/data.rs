use std::path::{Path, PathBuf};

use serde::Deserialize;

use crate::rules::Customer;

#[derive(Deserialize)]
struct CustomerFile {
    customers: Vec<Customer>,
}

/// Loads customers from the shared JSON file. The error text holds the path and the reason.
pub fn load_customers(path: &Path) -> Result<Vec<Customer>, String> {
    let fail = |e: &dyn std::fmt::Display| {
        format!("Cannot load customer data from {}: {}", path.display(), e)
    };
    let text = std::fs::read_to_string(path).map_err(|e| fail(&e))?;
    let file: CustomerFile = serde_json::from_str(text.strip_prefix('\u{feff}').unwrap_or(&text)).map_err(|e| fail(&e))?;
    for customer in &file.customers {
        for invoice in &customer.invoices {
            if invoice.amount_cents < 0 {
                return Err(fail(&format!("invoice {} has a negative amountCents", invoice.id)));
            }
        }
        for payment in &customer.payments {
            if payment.amount_cents < 0 {
                return Err(fail(&format!("payment {} has a negative amountCents", payment.id)));
            }
        }
    }
    Ok(file.customers)
}

/// Walks up from `start` looking for `data/customers.json`.
pub fn find_default_data_path(start: &Path) -> Option<PathBuf> {
    start
        .ancestors()
        .map(|dir| dir.join("data").join("customers.json"))
        .find(|candidate| candidate.is_file())
}
#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    fn write_temp(name: &str, body: &str) -> std::path::PathBuf {
        let path = std::env::temp_dir().join(format!("wod-{}-{name}", std::process::id()));
        std::fs::write(&path, body).unwrap();
        path
    }

    #[test]
    fn loads_the_repo_data_file() {
        let path = find_default_data_path(Path::new(env!("CARGO_MANIFEST_DIR"))).unwrap();
        let customers = load_customers(&path).unwrap();
        assert_eq!(customers.len(), 7);
        assert_eq!(customers[2].name, "Copper Kettle Café");
    }

    #[test]
    fn leading_utf8_bom_is_ignored() {
        let path = write_temp(
            "bom.json",
            "\u{feff}{\"customers\":[{\"id\":\"C1\",\"name\":\"X\",\"creditLimitCents\":1,\"invoices\":[],\"payments\":[]}]}",
        );
        let customers = load_customers(&path).unwrap();
        std::fs::remove_file(&path).ok();
        assert_eq!(customers.len(), 1);
    }

    #[test]
    fn unknown_status_is_an_error_naming_it() {
        let path = write_temp(
            "paid.json",
            r#"{"customers":[{"id":"C1","name":"X","creditLimitCents":1,
            "invoices":[{"id":"I","amountCents":1,"status":"paid","dueDate":"2026-01-01"}],"payments":[]}]}"#,
        );
        let err = load_customers(&path).unwrap_err();
        std::fs::remove_file(&path).ok();
        assert!(err.contains("paid"), "{err}");
        assert!(err.starts_with("Cannot load customer data from "), "{err}");
    }

    #[test]
    fn not_json_is_an_error() {
        let path = write_temp("bad.json", "not json");
        let err = load_customers(&path).unwrap_err();
        std::fs::remove_file(&path).ok();
        assert!(err.contains("Cannot load customer data"), "{err}");
    }

    #[test]
    fn missing_file_is_an_error() {
        let err = load_customers(Path::new("no/such/customers.json")).unwrap_err();
        assert!(
            err.contains("no/such/customers.json") || err.contains("no\\such"),
            "{err}"
        );
    }

    #[test]
    fn missing_due_date_is_an_error_naming_the_invoice() {
        let path = write_temp(
            "nodue.json",
            r#"{"customers":[{"id":"C1","name":"X","creditLimitCents":1,
            "invoices":[{"id":"INV-9","amountCents":1,"status":"open"}],"payments":[]}]}"#,
        );
        let err = load_customers(&path).unwrap_err();
        std::fs::remove_file(&path).ok();
        assert!(err.contains("INV-9"), "{err}");
        assert!(err.starts_with("Cannot load customer data from "), "{err}");
    }

    #[test]
    fn negative_invoice_amount_is_an_error_naming_it() {
        let path = write_temp(
            "neginv.json",
            r#"{"customers":[{"id":"C1","name":"X","creditLimitCents":1,
            "invoices":[{"id":"INV-NEG","amountCents":-1,"status":"open","dueDate":"2026-01-01"}],"payments":[]}]}"#,
        );
        let err = load_customers(&path).unwrap_err();
        std::fs::remove_file(&path).ok();
        assert!(err.contains("INV-NEG"), "{err}");
    }

    #[test]
    fn negative_payment_amount_is_an_error_naming_it() {
        let path = write_temp(
            "negpay.json",
            r#"{"customers":[{"id":"C1","name":"X","creditLimitCents":1,
            "invoices":[],"payments":[{"id":"PAY-NEG","amountCents":-1,"status":"cleared"}]}]}"#,
        );
        let err = load_customers(&path).unwrap_err();
        std::fs::remove_file(&path).ok();
        assert!(err.contains("PAY-NEG"), "{err}");
    }

    #[test]
    fn invalid_due_date_is_an_error_naming_the_invoice() {
        let path = write_temp(
            "baddue.json",
            r#"{"customers":[{"id":"C1","name":"X","creditLimitCents":1,
            "invoices":[{"id":"INV-8","amountCents":1,"status":"open","dueDate":"2027-02-29"}],"payments":[]}]}"#,
        );
        let err = load_customers(&path).unwrap_err();
        std::fs::remove_file(&path).ok();
        assert!(err.contains("INV-8"), "{err}");
    }
}
