use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct IsoDate {
    pub year: i32,
    pub month: u32,
    pub day: u32,
}

fn is_leap(year: i32) -> bool {
    (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

fn days_in_month(year: i32, month: u32) -> u32 {
    match month {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        _ if is_leap(year) => 29,
        _ => 28,
    }
}

/// Parses `YYYY-MM-DD` (ASCII digits only, a real Gregorian date, year 1-9999).
pub fn parse_iso_date(text: &str) -> Option<IsoDate> {
    let b = text.as_bytes();
    if b.len() != 10 || b[4] != b'-' || b[7] != b'-' {
        return None;
    }
    let digits = |range: std::ops::Range<usize>| -> Option<u32> {
        let part = &b[range];
        if !part.iter().all(|c| c.is_ascii_digit()) {
            return None;
        }
        Some(part.iter().fold(0, |acc, c| acc * 10 + u32::from(c - b'0')))
    };
    let year = digits(0..4)?;
    let month = digits(5..7)?;
    let day = digits(8..10)?;
    if year < 1 || !(1..=12).contains(&month) {
        return None;
    }
    let year = year as i32;
    if day < 1 || day > days_in_month(year, month) {
        return None;
    }
    Some(IsoDate { year, month, day })
}

impl IsoDate {
    /// The date `days` calendar days later (earlier when negative).
    pub fn add_days(self, days: i64) -> IsoDate {
        civil_from_days(day_number(&self) + days)
    }
}

/// Days since 1970-01-01 in the proleptic Gregorian calendar.
pub fn day_number(d: &IsoDate) -> i64 {
    let y = i64::from(d.year) - i64::from(d.month <= 2);
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let m = i64::from(d.month);
    let doy = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + i64::from(d.day) - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

fn civil_from_days(z: i64) -> IsoDate {
    let z = z + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let month = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    let year = (yoe + era * 400 + i64::from(month <= 2)) as i32;
    IsoDate { year, month, day }
}

/// Today's UTC calendar date (Ruling P1: the standard library has no local time zone).
pub fn today_utc() -> IsoDate {
    let secs = match SystemTime::now().duration_since(UNIX_EPOCH) {
        Ok(d) => d.as_secs() as i64,
        Err(e) => -(e.duration().as_secs() as i64),
    };
    civil_from_days(secs.div_euclid(86_400))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn d(text: &str) -> IsoDate {
        parse_iso_date(text).unwrap()
    }

    #[test]
    fn accepts_valid_dates() {
        for text in ["2026-12-01", "2028-02-29", "2000-02-29", "0001-01-01", "9999-12-31"] {
            assert!(parse_iso_date(text).is_some(), "input {text:?}");
        }
        assert_eq!(d("2028-02-29"), IsoDate { year: 2028, month: 2, day: 29 });
    }

    #[test]
    fn rejects_invalid_dates() {
        let cases = [
            "",
            "2027-02-29",
            "1900-02-29",
            "2026-02-30",
            "2026-13-01",
            "2026-00-10",
            "2026-12-00",
            "0000-01-01",
            "2026-12-1",
            "2026/12/01",
            "20261201",
            "2026-12-01T00:00",
            " 2026-12-01",
            "2026-12-01 ",
            "２０２６-12-01",
            "+026-12-01",
        ];
        for text in cases {
            assert_eq!(parse_iso_date(text), None, "input {text:?}");
        }
    }

    #[test]
    fn day_differences() {
        let cases = [
            ("2026-11-20", "2026-12-21", 31),
            ("2026-11-20", "2026-12-20", 30),
            ("2026-11-10", "2026-12-11", 31),
            ("2026-11-12", "2027-01-15", 64),
            ("2026-10-01", "2026-12-01", 61),
            ("2028-02-28", "2028-03-01", 2),
            ("2027-02-28", "2027-03-01", 1),
            ("2026-12-21", "2026-11-20", -31),
        ];
        for (from, to, days) in cases {
            assert_eq!(day_number(&d(to)) - day_number(&d(from)), days, "{from} -> {to}");
        }
    }

    #[test]
    fn day_number_anchors_and_round_trip() {
        assert_eq!(day_number(&d("1970-01-01")), 0);
        for text in ["0001-01-01", "1900-03-01", "2000-02-29", "2026-12-01", "9999-12-31"] {
            assert_eq!(civil_from_days(day_number(&d(text))), d(text), "{text}");
        }
    }

    #[test]
    fn add_days_crosses_month_and_year() {
        for (from, days, to) in [
            ("2026-12-01", 30, "2026-12-31"),
            ("2026-12-31", 30, "2027-01-30"),
            ("2028-02-15", 30, "2028-03-16"),
        ] {
            assert_eq!(d(from).add_days(days), d(to), "{from} + {days}");
        }
        assert_eq!(d("2026-03-01").add_days(-1), d("2026-02-28"));
    }

    #[test]
    fn today_is_a_plausible_valid_date() {
        let t = today_utc();
        assert!(t.year >= 2026);
        assert!(parse_iso_date(&format!("{:04}-{:02}-{:02}", t.year, t.month, t.day)).is_some());
    }
}
