use serde::Serialize;

pub const MAX_QUANTITY: u32 = 9999;
pub const MAX_ORDER_TOTAL_CENTS: i64 = 99_999_999_999;

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PriceBreak {
    pub min_quantity: u32,
    pub unit_price_cents: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Product {
    pub id: String,
    pub name: String,
    pub available_quantity: u32,
    pub breaks: Vec<PriceBreak>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OrderLineInput {
    pub product_id: String,
    pub quantity: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PricedLine {
    pub product_id: String,
    pub product_name: String,
    pub quantity: u32,
    pub priced_quantity: u32,
    pub unit_price_cents: i64,
    pub break_min_quantity: u32,
    pub line_total_cents: i64,
    pub allocated_quantity: u32,
    pub short_quantity: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PricedOrder {
    pub lines: Vec<PricedLine>,
    pub order_total_cents: i64,
}

/// `line` is 1-based.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PricingError {
    InvalidQuantity { line: usize },
    UnknownProduct { line: usize },
    OrderTotalTooLarge,
}

/// One to four ASCII digits, value 1 to 9999. Leading zeros are allowed.
pub fn parse_quantity(text: &str) -> Option<u32> {
    let bytes = text.as_bytes();
    if bytes.is_empty() || bytes.len() > 4 || !bytes.iter().all(|b| (b'0'..=b'9').contains(b)) {
        return None;
    }
    let value = bytes
        .iter()
        .fold(0u32, |acc, b| acc * 10 + u32::from(b - b'0'));
    (value >= 1).then_some(value)
}

/// The last break whose minimum the quantity has reached; the first break when none beyond it has.
pub fn reached_break(p: &Product, quantity: u32) -> &PriceBreak {
    let mut reached = &p.breaks[0];
    for b in &p.breaks[1..] {
        if quantity >= b.min_quantity {
            reached = b;
        }
    }
    reached
}

pub fn price_order(
    catalogue: &[Product],
    lines: &[OrderLineInput],
) -> Result<PricedOrder, PricingError> {
    // Pass 1: per line in request order, quantity grammar then product.
    let mut parsed: Vec<(&Product, u32)> = Vec::with_capacity(lines.len());
    for (index, line) in lines.iter().enumerate() {
        let number = index + 1;
        let quantity = parse_quantity(&line.quantity)
            .ok_or(PricingError::InvalidQuantity { line: number })?;
        let product = catalogue
            .iter()
            .find(|p| p.id == line.product_id)
            .ok_or(PricingError::UnknownProduct { line: number })?;
        parsed.push((product, quantity));
    }

    // Pass 2: combined quantity per product; report the line where it first goes over the limit.
    let mut combined: Vec<(&str, u32)> = Vec::new();
    for (index, (product, quantity)) in parsed.iter().enumerate() {
        let slot = match combined.iter().position(|(id, _)| *id == product.id) {
            Some(slot) => slot,
            None => {
                combined.push((product.id.as_str(), 0));
                combined.len() - 1
            }
        };
        combined[slot].1 += quantity;
        if combined[slot].1 > MAX_QUANTITY {
            return Err(PricingError::InvalidQuantity { line: index + 1 });
        }
    }

    // Pass 3: pricing, with the total limit checked after every multiplication and addition.
    let mut priced = Vec::with_capacity(parsed.len());
    let mut total: i64 = 0;
    for (product, quantity) in &parsed {
        let priced_quantity = combined
            .iter()
            .find(|(id, _)| *id == product.id)
            .map_or(*quantity, |(_, q)| *q);
        let price_break = reached_break(product, priced_quantity);
        let line_total = i64::from(*quantity)
            .checked_mul(price_break.unit_price_cents)
            .filter(|t| *t <= MAX_ORDER_TOTAL_CENTS)
            .ok_or(PricingError::OrderTotalTooLarge)?;
        total = total
            .checked_add(line_total)
            .filter(|t| *t <= MAX_ORDER_TOTAL_CENTS)
            .ok_or(PricingError::OrderTotalTooLarge)?;
        priced.push(PricedLine {
            product_id: product.id.clone(),
            product_name: product.name.clone(),
            quantity: *quantity,
            priced_quantity,
            unit_price_cents: price_break.unit_price_cents,
            break_min_quantity: price_break.min_quantity,
            line_total_cents: line_total,
            allocated_quantity: 0,
            short_quantity: 0,
        });
    }
    Ok(PricedOrder {
        lines: priced,
        order_total_cents: total,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pb(min: u32, price: i64) -> PriceBreak {
        PriceBreak {
            min_quantity: min,
            unit_price_cents: price,
        }
    }

    fn product(id: &str, name: &str, available: u32, breaks: Vec<PriceBreak>) -> Product {
        Product {
            id: id.into(),
            name: name.into(),
            available_quantity: available,
            breaks,
        }
    }

    pub(crate) fn catalogue() -> Vec<Product> {
        vec![
            product("P001", "Crushed tomatoes, carton of 12", 60, vec![pb(1, 1200), pb(10, 1050), pb(50, 900)]),
            product("P002", "Basmati rice, 10 kg sack", 30, vec![pb(1, 2850), pb(5, 2700), pb(25, 2000)]),
            product("P003", "Paper napkins, case of 2000", 9999, vec![pb(1, 1999)]),
            product("P004", "Cool-room shelving unit", 4, vec![pb(1, 250000), pb(5, 230000)]),
            product("P005", "Walk-in cool room, prefabricated", 9999, vec![pb(1, 500000)]),
            product("P006", "Commercial ice machine", 0, vec![pb(1, 180000)]),
        ]
    }

    fn input(pairs: &[(&str, &str)]) -> Vec<OrderLineInput> {
        pairs
            .iter()
            .map(|(p, q)| OrderLineInput {
                product_id: (*p).into(),
                quantity: (*q).into(),
            })
            .collect()
    }

    fn price(pairs: &[(&str, &str)]) -> Result<PricedOrder, PricingError> {
        price_order(&catalogue(), &input(pairs))
    }

    fn shape(order: &PricedOrder) -> Vec<(i64, u32, u32, i64)> {
        order
            .lines
            .iter()
            .map(|l| (l.unit_price_cents, l.break_min_quantity, l.priced_quantity, l.line_total_cents))
            .collect()
    }

    #[test]
    fn quantity_table_valid() {
        for (text, value) in [("1", 1), ("9999", 9999), ("010", 10), ("0001", 1)] {
            assert_eq!(parse_quantity(text), Some(value), "{text}");
        }
    }

    #[test]
    fn quantity_table_invalid() {
        for text in [
            "0", "0000", "-1", "+1", "1.5", "", " 5", "5 ", "10000", "00001", "1e3", "\u{ff11}\u{ff10}",
            "\u{663}",
        ] {
            assert_eq!(parse_quantity(text), None, "{text:?}");
        }
    }

    #[test]
    fn pricing_single_lines() {
        let o = price(&[("P001", "9")]).unwrap();
        assert_eq!(o.order_total_cents, 10800);
        assert_eq!(shape(&o), vec![(1200, 1, 9, 10800)]);
        let o = price(&[("P001", "10")]).unwrap();
        assert_eq!(o.order_total_cents, 10500);
        assert_eq!(o.lines[0].unit_price_cents, 1050);
        assert_eq!(o.lines[0].break_min_quantity, 10);
        let o = price(&[("P001", "50")]).unwrap();
        assert_eq!(o.order_total_cents, 45000);
        assert_eq!(o.lines[0].unit_price_cents, 900);
        assert_eq!(o.lines[0].break_min_quantity, 50);
    }

    #[test]
    fn same_product_lines_combine() {
        let o = price(&[("P001", "6"), ("P001", "6")]).unwrap();
        assert_eq!(o.order_total_cents, 12600);
        assert_eq!(shape(&o), vec![(1050, 10, 12, 6300), (1050, 10, 12, 6300)]);
    }

    #[test]
    fn interleaved_lines_combine_and_keep_order() {
        let o = price(&[("P002", "3"), ("P001", "2"), ("P002", "2")]).unwrap();
        assert_eq!(o.order_total_cents, 15900);
        let totals: Vec<i64> = o.lines.iter().map(|l| l.line_total_cents).collect();
        assert_eq!(totals, vec![8100, 2400, 5400]);
        assert_eq!(o.lines[0].priced_quantity, 5);
        assert_eq!(o.lines[0].unit_price_cents, 2700);
        assert_eq!(o.lines[1].priced_quantity, 2);
        assert_eq!(o.lines[2].priced_quantity, 5);
        assert_eq!(o.lines[2].unit_price_cents, 2700);
        let ids: Vec<&str> = o.lines.iter().map(|l| l.product_id.as_str()).collect();
        assert_eq!(ids, vec!["P002", "P001", "P002"]);
    }

    #[test]
    fn total_past_32_bits_does_not_wrap() {
        assert_eq!(price(&[("P005", "9999")]).unwrap().order_total_cents, 4_999_500_000);
    }

    #[test]
    fn combined_quantity_over_limit_names_the_crossing_line() {
        assert_eq!(
            price(&[("P003", "9999"), ("P003", "1")]),
            Err(PricingError::InvalidQuantity { line: 2 })
        );
        assert_eq!(
            price(&[("P003", "5000"), ("P001", "1"), ("P003", "5000")]),
            Err(PricingError::InvalidQuantity { line: 3 })
        );
    }

    #[test]
    fn validation_is_per_line_before_combined() {
        assert_eq!(
            price(&[("P999", "1"), ("P001", "0")]),
            Err(PricingError::UnknownProduct { line: 1 })
        );
        assert_eq!(
            price(&[("P999", "abc")]),
            Err(PricingError::InvalidQuantity { line: 1 })
        );
        assert_eq!(
            price(&[("P003", "9999"), ("P003", "1"), ("P999", "1")]),
            Err(PricingError::UnknownProduct { line: 3 })
        );
    }

    #[test]
    fn total_limit() {
        let cat = vec![
            product("X", "X", 9999, vec![pb(1, 99_999_999_999)]),
            product("Y", "Y", 9999, vec![pb(1, 1)]),
        ];
        let run = |pairs: &[(&str, &str)]| price_order(&cat, &input(pairs));
        assert_eq!(run(&[("X", "1")]).unwrap().order_total_cents, 99_999_999_999);
        assert_eq!(run(&[("X", "1"), ("Y", "1")]), Err(PricingError::OrderTotalTooLarge));
        assert_eq!(run(&[("X", "2")]), Err(PricingError::OrderTotalTooLarge));
    }
}
