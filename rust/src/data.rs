use std::path::{Path, PathBuf};

use serde::Deserialize;

use crate::pricing::{MAX_ORDER_TOTAL_CENTS, MAX_QUANTITY, PriceBreak, Product};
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

/// Loads the price catalogue and validates every catalogue rule. The error text holds the path,
/// the product id (or its 1-based position when the id is the problem) and the reason.
pub fn load_products(path: &Path) -> Result<Vec<Product>, String> {
    let fail = |e: &dyn std::fmt::Display| {
        format!("Cannot load product data from {}: {}", path.display(), e)
    };
    let text = std::fs::read_to_string(path).map_err(|e| fail(&e))?;
    let root: serde_json::Value =
        serde_json::from_str(text.strip_prefix('\u{feff}').unwrap_or(&text)).map_err(|e| fail(&e))?;
    let entries = root
        .get("products")
        .and_then(|v| v.as_array())
        .ok_or_else(|| fail(&"missing products array"))?;
    let mut products: Vec<Product> = Vec::with_capacity(entries.len());
    for (index, entry) in entries.iter().enumerate() {
        let product = parse_product(entry, index + 1).map_err(|e| fail(&e))?;
        if products.iter().any(|p| p.id == product.id) {
            return Err(fail(&format!("product {} is a duplicate id", product.id)));
        }
        products.push(product);
    }
    Ok(products)
}

fn parse_product(entry: &serde_json::Value, position: usize) -> Result<Product, String> {
    let id = match entry.get("id").and_then(|v| v.as_str()) {
        Some(id) if !id.is_empty() => id,
        _ => return Err(format!("product {position} has an empty or missing id")),
    };
    let name = match entry.get("name").and_then(|v| v.as_str()) {
        Some(name) if !name.is_empty() => name,
        _ => return Err(format!("product {id} has an empty or missing name")),
    };
    let available_quantity = entry
        .get("availableQuantity")
        .and_then(|v| v.as_u64())
        .filter(|q| *q <= u64::from(MAX_QUANTITY))
        .ok_or_else(|| format!("product {id} has an availableQuantity that is not an integer from 0 to 9999"))?
        as u32;
    let raw_breaks = match entry.get("breaks").and_then(|v| v.as_array()) {
        Some(list) if !list.is_empty() => list,
        _ => return Err(format!("product {id} has missing or empty breaks")),
    };
    let mut breaks: Vec<PriceBreak> = Vec::with_capacity(raw_breaks.len());
    for raw in raw_breaks {
        let min_quantity = raw
            .get("minQuantity")
            .and_then(|v| v.as_u64())
            .filter(|m| (1..=u64::from(MAX_QUANTITY)).contains(m))
            .ok_or_else(|| format!("product {id} has a minQuantity that is not an integer from 1 to 9999"))?
            as u32;
        let unit_price_cents = raw
            .get("unitPriceCents")
            .and_then(|v| v.as_i64())
            .filter(|p| (1..=MAX_ORDER_TOTAL_CENTS).contains(p))
            .ok_or_else(|| format!("product {id} has a unitPriceCents that is not an integer from 1 to 99999999999"))?;
        match breaks.last() {
            None if min_quantity != 1 => {
                return Err(format!("product {id} first break must start at minQuantity 1"));
            }
            Some(last) if min_quantity <= last.min_quantity => {
                return Err(format!("product {id} minQuantity values must be strictly increasing"));
            }
            _ => {}
        }
        breaks.push(PriceBreak { min_quantity, unit_price_cents });
    }
    Ok(Product { id: id.to_string(), name: name.to_string(), available_quantity, breaks })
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

    fn products_error(body: &str) -> String {
        static NEXT: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let n = NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let path = write_temp(&format!("products-{n}.json"), body);
        let err = load_products(&path).unwrap_err();
        std::fs::remove_file(&path).ok();
        err
    }

    #[test]
    fn loads_the_repo_catalogue() {
        let path = find_default_data_path(Path::new(env!("CARGO_MANIFEST_DIR")))
            .unwrap()
            .with_file_name("products.json");
        let products = load_products(&path).unwrap();
        assert_eq!(products.len(), 6);
        assert_eq!(products[0].id, "P001");
        assert_eq!(products[0].breaks.len(), 3);
        assert_eq!(products[0].breaks[1].min_quantity, 10);
        assert_eq!(products[0].breaks[1].unit_price_cents, 1050);
        let stock: Vec<(&str, u32)> =
            products.iter().map(|p| (p.id.as_str(), p.available_quantity)).collect();
        assert_eq!(
            stock,
            vec![("P001", 60), ("P002", 30), ("P003", 9999), ("P004", 4), ("P005", 9999), ("P006", 0)]
        );
    }

    #[test]
    fn available_quantity_loader_table() {
        let with = |field: &str| {
            format!(r#"{{"products":[{{"id":"PX","name":"N",{field}"breaks":[{{"minQuantity":1,"unitPriceCents":100}}]}}]}}"#)
        };
        for (label, field) in [
            ("missing", ""),
            ("negative", r#""availableQuantity":-1,"#),
            ("over 9999", r#""availableQuantity":10000,"#),
            ("string", r#""availableQuantity":"4","#),
            ("fraction", r#""availableQuantity":1.5,"#),
            ("null", r#""availableQuantity":null,"#),
        ] {
            let err = products_error(&with(field));
            assert!(err.starts_with("Cannot load product data from "), "{label}: {err}");
            assert!(err.contains("PX") && err.contains("availableQuantity"), "{label}: {err}");
        }
        for (field, expected) in [(r#""availableQuantity":0,"#, 0), (r#""availableQuantity":9999,"#, 9999)] {
            static NEXT: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(100);
            let n = NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            let path = write_temp(&format!("products-ok-{n}.json"), &with(field));
            let products = load_products(&path).unwrap();
            std::fs::remove_file(&path).ok();
            assert_eq!(products[0].available_quantity, expected);
        }
    }

    #[test]
    fn catalogue_load_errors_name_the_product() {
        let cases: Vec<(&str, String)> = vec![
            ("first break not 1", r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[{"minQuantity":5,"unitPriceCents":100}]}"#.into()),
            ("not increasing", r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":100},{"minQuantity":10,"unitPriceCents":90},{"minQuantity":10,"unitPriceCents":80}]}"#.into()),
            ("min over 9999", r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":100},{"minQuantity":10000,"unitPriceCents":90}]}"#.into()),
            ("price zero", r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":0}]}"#.into()),
            ("price over limit", r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":100000000000}]}"#.into()),
            ("price string", r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":"1200"}]}"#.into()),
            ("price fraction", r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":12.5}]}"#.into()),
            ("min fraction", r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[{"minQuantity":1.0,"unitPriceCents":100}]}"#.into()),
            ("min string", r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[{"minQuantity":"1","unitPriceCents":100}]}"#.into()),
            ("empty name", r#"{"id":"PX","name":"","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":100}]}"#.into()),
            ("empty breaks", r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[]}"#.into()),
            ("missing breaks", r#"{"id":"PX","name":"N","availableQuantity":5}"#.into()),
        ];
        for (label, product) in cases {
            let err = products_error(&format!(r#"{{"products":[{product}]}}"#));
            assert!(err.starts_with("Cannot load product data from "), "{label}: {err}");
            assert!(err.contains("PX"), "{label}: {err}");
        }
    }

    #[test]
    fn catalogue_duplicate_and_empty_ids_are_errors() {
        let one = r#"{"id":"PX","name":"N","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":100}]}"#;
        let err = products_error(&format!(r#"{{"products":[{one},{one}]}}"#));
        assert!(err.contains("PX") && err.contains("duplicate"), "{err}");
        let err = products_error(r#"{"products":[{"id":"","name":"N","availableQuantity":5,"breaks":[{"minQuantity":1,"unitPriceCents":100}]}]}"#);
        assert!(err.contains("product 1"), "{err}");
    }

    #[test]
    fn catalogue_not_json_or_missing_is_an_error() {
        assert!(products_error("not json").starts_with("Cannot load product data from "));
        let err = load_products(Path::new("no/such/products.json")).unwrap_err();
        assert!(err.contains("Cannot load product data"), "{err}");
    }
}
