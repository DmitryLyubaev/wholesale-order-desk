use std::collections::HashMap;

use crate::pricing::{PricedLine, Product};

/// A product that at least one order line could not be fully allocated for.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StockShortage {
    pub product_id: String,
    pub ordered_quantity: u32,
    pub available_quantity: u32,
}

/// Walks the lines in request order, giving each what is left of its product's stock.
pub fn allocate(products: &[Product], lines: &mut [PricedLine]) {
    let mut left: HashMap<&str, u32> = products
        .iter()
        .map(|p| (p.id.as_str(), p.available_quantity))
        .collect();
    for line in lines.iter_mut() {
        let remaining = left.get_mut(line.product_id.as_str());
        let allocated = match remaining {
            Some(remaining) => {
                let allocated = line.quantity.min(*remaining);
                *remaining -= allocated;
                allocated
            }
            None => 0,
        };
        line.allocated_quantity = allocated;
        line.short_quantity = line.quantity - allocated;
    }
}

/// The products with at least one short line, in the order of each product's first line.
/// Ordered is the combined quantity over every line of the product.
pub fn shortages(products: &[Product], lines: &[PricedLine]) -> Vec<StockShortage> {
    let mut seen: Vec<&str> = Vec::new();
    for line in lines {
        if !seen.contains(&line.product_id.as_str()) {
            seen.push(line.product_id.as_str());
        }
    }
    seen.into_iter()
        .filter(|id| lines.iter().any(|l| l.product_id == *id && l.short_quantity > 0))
        .map(|id| StockShortage {
            product_id: id.to_string(),
            ordered_quantity: lines.iter().filter(|l| l.product_id == id).map(|l| l.quantity).sum(),
            available_quantity: products
                .iter()
                .find(|p| p.id == id)
                .map_or(0, |p| p.available_quantity),
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pricing::{OrderLineInput, PriceBreak, price_order};

    fn catalogue() -> Vec<Product> {
        let p = |id: &str, name: &str, available, price| Product {
            id: id.into(),
            name: name.into(),
            available_quantity: available,
            breaks: vec![PriceBreak { min_quantity: 1, unit_price_cents: price }],
        };
        vec![
            p("P001", "Crushed tomatoes, carton of 12", 60, 1200),
            p("P002", "Basmati rice, 10 kg sack", 30, 2850),
            p("P003", "Paper napkins, case of 2000", 9999, 1999),
            p("P004", "Cool-room shelving unit", 4, 250000),
            p("P005", "Walk-in cool room, prefabricated", 9999, 500000),
            p("P006", "Commercial ice machine", 0, 180000),
        ]
    }

    fn allocated(pairs: &[(&str, &str)]) -> (Vec<PricedLine>, Vec<StockShortage>) {
        let products = catalogue();
        let inputs: Vec<OrderLineInput> = pairs
            .iter()
            .map(|(p, q)| OrderLineInput { product_id: (*p).into(), quantity: (*q).into() })
            .collect();
        let mut order = price_order(&products, &inputs).unwrap();
        allocate(&products, &mut order.lines);
        let short = shortages(&products, &order.lines);
        (order.lines, short)
    }

    fn item(id: &str, ordered: u32, available: u32) -> StockShortage {
        StockShortage {
            product_id: id.into(),
            ordered_quantity: ordered,
            available_quantity: available,
        }
    }

    #[test]
    fn shared_allocation_table() {
        let cases: Vec<(Vec<(&str, &str)>, Vec<(u32, u32)>, Vec<StockShortage>)> = vec![
            (vec![("P001", "60")], vec![(60, 0)], vec![]),
            (vec![("P001", "61")], vec![(60, 1)], vec![item("P001", 61, 60)]),
            (vec![("P001", "40"), ("P001", "21")], vec![(40, 0), (20, 1)], vec![item("P001", 61, 60)]),
            (vec![("P001", "30"), ("P001", "30")], vec![(30, 0), (30, 0)], vec![]),
            (vec![("P001", "60"), ("P001", "5")], vec![(60, 0), (0, 5)], vec![item("P001", 65, 60)]),
            (
                vec![("P001", "31"), ("P006", "1"), ("P001", "30")],
                vec![(31, 0), (0, 1), (29, 1)],
                vec![item("P001", 61, 60), item("P006", 1, 0)],
            ),
            (
                vec![("P006", "2"), ("P001", "1"), ("P006", "3")],
                vec![(0, 2), (1, 0), (0, 3)],
                vec![item("P006", 5, 0)],
            ),
            (vec![("P003", "9999")], vec![(9999, 0)], vec![]),
        ];
        for (pairs, expected_lines, expected_short) in cases {
            let (lines, short) = allocated(&pairs);
            let got: Vec<(u32, u32)> =
                lines.iter().map(|l| (l.allocated_quantity, l.short_quantity)).collect();
            assert_eq!(got, expected_lines, "{pairs:?}");
            assert_eq!(short, expected_short, "{pairs:?}");
        }
    }

    #[test]
    fn allocation_leaves_prices_unchanged() {
        let (lines, _) = allocated(&[("P001", "61")]);
        assert_eq!(lines[0].quantity, 61);
        assert_eq!(lines[0].line_total_cents, 61 * 1200);
    }
}
