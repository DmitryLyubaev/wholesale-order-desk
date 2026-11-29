/// Parses an order total such as `2500.5` into cents. Accepts only
/// `^[0-9]{1,9}(\.[0-9]{1,2})?$` (ASCII digits) and a value above zero.
pub fn parse_order_total(text: &str) -> Option<i64> {
    let (whole, frac) = match text.split_once('.') {
        Some((w, f)) => (w, f),
        None => (text, ""),
    };
    let has_point = text.contains('.');
    let whole_ok = (1..=9).contains(&whole.len()) && whole.bytes().all(|b| b.is_ascii_digit());
    let frac_ok = if has_point {
        (1..=2).contains(&frac.len()) && frac.bytes().all(|b| b.is_ascii_digit())
    } else {
        true
    };
    if !whole_ok || !frac_ok {
        return None;
    }
    let dollars: i64 = whole.parse().ok()?;
    let cents: i64 = match frac.len() {
        0 => 0,
        1 => frac.parse::<i64>().ok()? * 10,
        _ => frac.parse().ok()?,
    };
    let total = dollars * 100 + cents;
    (total > 0).then_some(total)
}

/// Formats cents as `$1,234.56`; negatives read `-$200.00`. Locale independent.
pub fn format_money(cents: i64) -> String {
    let abs = cents.unsigned_abs();
    let digits = (abs / 100).to_string();
    let mut grouped = String::new();
    for (i, ch) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i).is_multiple_of(3) {
            grouped.push(',');
        }
        grouped.push(ch);
    }
    let sign = if cents < 0 { "-" } else { "" };
    format!("{sign}${grouped}.{:02}", abs % 100)
}
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_valid_totals() {
        let cases = [
            ("2500", 250000),
            ("2500.5", 250050),
            ("2500.01", 250001),
            ("0.01", 1),
            ("007.50", 750),
            ("999999999.99", 99999999999),
        ];
        for (text, cents) in cases {
            assert_eq!(parse_order_total(text), Some(cents), "input {text:?}");
        }
    }

    #[test]
    fn rejects_invalid_totals() {
        let cases = [
            "",
            "0",
            "0.00",
            "-5.00",
            "+5",
            "10.001",
            "1,000.00",
            " 10.00",
            "10.00 ",
            "$10",
            "1.",
            ".5",
            "1e3",
            "１０.00",
            "1000000000.00",
            "abc",
        ];
        for text in cases {
            assert_eq!(parse_order_total(text), None, "input {text:?}");
        }
    }

    #[test]
    fn formats_money() {
        let cases = [
            (0, "$0.00"),
            (1, "$0.01"),
            (50, "$0.50"),
            (250000, "$2,500.00"),
            (100000000, "$1,000,000.00"),
            (99999999999, "$999,999,999.99"),
            (-20000, "-$200.00"),
            (-1, "-$0.01"),
        ];
        for (cents, text) in cases {
            assert_eq!(format_money(cents), text, "cents {cents}");
        }
    }
}
