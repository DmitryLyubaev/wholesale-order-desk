use std::path::{Path, PathBuf};
use std::sync::Arc;

use axum::Router;
use axum::body::Body;
use axum::http::{Method, Request, StatusCode, header};
use http_body_util::BodyExt;
use tower::ServiceExt;
use wholesale_order_desk::{api, find_default_data_path, load_customers, load_products};

fn app() -> Router {
    let data = find_default_data_path(Path::new(env!("CARGO_MANIFEST_DIR"))).unwrap();
    let customers = Arc::new(load_customers(&data).unwrap());
    let products = Arc::new(load_products(&data.with_file_name("products.json")).unwrap());
    api::router(customers, products, PathBuf::from("no-such-web-dir"))
}

async fn send(req: Request<Body>) -> (StatusCode, String, axum::http::HeaderMap) {
    let resp = app().oneshot(req).await.unwrap();
    let status = resp.status();
    let headers = resp.headers().clone();
    let bytes = resp.into_body().collect().await.unwrap().to_bytes();
    (status, String::from_utf8(bytes.to_vec()).unwrap(), headers)
}

async fn post_with(content_type: &str, body: &str) -> (StatusCode, serde_json::Value) {
    let req = Request::post("/api/credit-checks")
        .header(header::CONTENT_TYPE, content_type)
        .body(Body::from(body.to_owned()))
        .unwrap();
    let (status, text, _) = send(req).await;
    (status, serde_json::from_str(&text).unwrap())
}

async fn post(body: &str) -> (StatusCode, serde_json::Value) {
    post_with("application/json", body).await
}

#[tokio::test]
async fn one_cent_over_is_held() {
    let (status, v) = post(r#"{"customerId":"C001","orderTotal":"2500.01","asOfDate":"2026-12-01"}"#).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(v["decision"], "hold");
    assert_eq!(v["shortfallCents"], 1);
    assert_eq!(v["reasonCode"], "EXCEEDS_AVAILABLE_CREDIT");
}

#[tokio::test]
async fn overdue_and_over_limit_gives_twenty_fields_and_both_reasons() {
    let (status, v) = post(r#"{"customerId":"C001","orderTotal":"2500.01","asOfDate":"2026-12-21"}"#).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(v.as_object().unwrap().len(), 20);
    assert_eq!(v["holdReasons"], serde_json::json!(["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"]));
}

#[tokio::test]
async fn approve_writes_explicit_null_oldest_overdue_invoice() {
    let (status, v) = post(r#"{"customerId":"C001","orderTotal":"10.00","asOfDate":"2026-12-20"}"#).await;
    assert_eq!(status, StatusCode::OK);
    let o = v.as_object().unwrap();
    assert_eq!(o.len(), 20);
    assert!(o["oldestOverdueInvoiceId"].is_null());
    assert!(o["oldestOverdueDays"].is_null());
    assert_eq!(v["holdReasons"], serde_json::json!([]));
}

#[tokio::test]
async fn impossible_or_empty_as_of_date_is_invalid_as_of_date() {
    for date in ["2027-02-29", ""] {
        let body = format!(r#"{{"customerId":"C001","orderTotal":"10.00","asOfDate":"{date}"}}"#);
        let (status, v) = post(&body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(v["error"]["code"], "INVALID_AS_OF_DATE", "{body}");
    }
}

#[tokio::test]
async fn non_string_as_of_date_is_invalid_request() {
    for value in ["null", "20261201", "true", "[]", "{}"] {
        let body = format!(r#"{{"customerId":"C001","orderTotal":"10.00","asOfDate":{value}}}"#);
        let (status, v) = post(&body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(v["error"]["code"], "INVALID_REQUEST", "{body}");
    }
}

#[tokio::test]
async fn bad_order_total_beats_bad_as_of_date_which_beats_unknown_customer() {
    let (status, v) = post(r#"{"customerId":"C001","orderTotal":"abc","asOfDate":"2027-02-29"}"#).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "INVALID_ORDER_TOTAL");
    let (status, v) = post(r#"{"customerId":"C999","orderTotal":"10.00","asOfDate":"2027-02-29"}"#).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "INVALID_AS_OF_DATE");
}

#[tokio::test]
async fn omitted_as_of_date_uses_default_and_approves() {
    let (status, v) = post(r#"{"customerId":"C002","orderTotal":"100.00"}"#).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(v["decision"], "approve");
}

#[tokio::test]
async fn unknown_customer_is_404() {
    let (status, v) = post(r#"{"customerId":"C999","orderTotal":"10.00"}"#).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert_eq!(v["error"]["code"], "CUSTOMER_NOT_FOUND");
}

#[tokio::test]
async fn invalid_total_is_400_even_for_unknown_customer() {
    let (status, v) = post(r#"{"customerId":"C001","orderTotal":"abc"}"#).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "INVALID_ORDER_TOTAL");
    let (status, v) = post(r#"{"customerId":"C999","orderTotal":"abc"}"#).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "INVALID_ORDER_TOTAL");
}

#[tokio::test]
async fn malformed_bodies_are_invalid_request() {
    for body in [
        "not json",
        "{}",
        r#"{"customerId":"C001"}"#,
        r#"{"customerId":"C001","orderTotal":2500.01}"#,
        r#"{"customerId":1,"orderTotal":"10.00"}"#,
        "[]",
        "null",
        "",
    ] {
        let (status, v) = post(body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(v["error"]["code"], "INVALID_REQUEST", "{body}");
    }
}

#[tokio::test]
async fn leading_utf8_bom_in_body_is_ignored() {
    let (status, v) = post("\u{feff}{\"customerId\":\"C001\",\"orderTotal\":\"2500.01\",\"asOfDate\":\"2026-12-01\"}").await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(v["decision"], "hold");
}

#[tokio::test]
async fn lone_surrogate_escape_is_invalid_request() {
    for body in [
        r#"{"customerId":"\ud800","orderTotal":"10.00"}"#,
        r#"{"customerId":"C001","orderTotal":"\ud800"}"#,
        r#"{"customerId":"C001","orderTotal":"10.00","asOfDate":"\ud800"}"#,
    ] {
        let (status, v) = post(body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(v["error"]["code"], "INVALID_REQUEST", "{body}");
    }
}

#[tokio::test]
async fn non_json_content_type_is_still_invalid_request() {
    let (status, v) = post_with("text/plain", "hello").await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "INVALID_REQUEST");
}

#[tokio::test]
async fn customers_lists_seven_in_file_order() {
    let (status, text, _) = send(Request::get("/api/customers").body(Body::empty()).unwrap()).await;
    assert_eq!(status, StatusCode::OK);
    let v: serde_json::Value = serde_json::from_str(&text).unwrap();
    let items = v.as_array().unwrap();
    assert_eq!(items.len(), 7);
    assert!(
        text.starts_with(
            r#"[{"id":"C001","name":"Harbour Foods","creditLimitCents":500000,"balanceOwedCents":250000,"pendingPaymentsCents":70000},"#
        ),
        "{text}"
    );
}

#[tokio::test]
async fn cors_preflight_allows_port_5101_and_5102() {
    for origin in ["http://localhost:5101", "http://localhost:5102"] {
        let req = Request::builder()
            .method(Method::OPTIONS)
            .uri("/api/credit-checks")
            .header(header::ORIGIN, origin)
            .header(header::ACCESS_CONTROL_REQUEST_METHOD, "POST")
            .header(header::ACCESS_CONTROL_REQUEST_HEADERS, "content-type")
            .body(Body::empty())
            .unwrap();
        let (_, _, headers) = send(req).await;
        assert_eq!(headers[header::ACCESS_CONTROL_ALLOW_ORIGIN], origin);
    }
}

#[tokio::test]
async fn missing_web_dir_does_not_break_the_api() {
    let (status, _, _) = send(Request::get("/").body(Body::empty()).unwrap()).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}

async fn post_raw(body: &str) -> (StatusCode, String) {
    let req = Request::post("/api/credit-checks")
        .header(header::CONTENT_TYPE, "application/json")
        .body(Body::from(body.to_owned()))
        .unwrap();
    let (status, text, _) = send(req).await;
    (status, text)
}

#[tokio::test]
async fn cc46_two_lines_over_http() {
    let (status, v) = post(
        r#"{"customerId":"C002","lines":[{"productId":"P001","quantity":"6"},{"productId":"P001","quantity":"6"}],"asOfDate":"2026-12-01"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(v.as_object().unwrap().len(), 20);
    let lines = v["lines"].as_array().unwrap();
    assert_eq!(lines.len(), 2);
    for line in lines {
        assert_eq!(line.as_object().unwrap().len(), 9);
    }
    assert_eq!(v["orderTotalCents"], 12600);
}

#[tokio::test]
async fn cc01_typed_total_writes_lines_null() {
    let (status, text) = post_raw(r#"{"customerId":"C001","orderTotal":"1000.00","asOfDate":"2026-12-01"}"#).await;
    assert_eq!(status, StatusCode::OK);
    assert!(text.contains(r#""lines":null"#), "{text}");
}

#[tokio::test]
async fn products_lists_six_in_file_order() {
    let (status, text, _) = send(Request::get("/api/products").body(Body::empty()).unwrap()).await;
    assert_eq!(status, StatusCode::OK);
    let v: serde_json::Value = serde_json::from_str(&text).unwrap();
    let items = v.as_array().unwrap();
    assert_eq!(items.len(), 6);
    assert_eq!(items[0]["id"], "P001");
    assert_eq!(
        items[0]["breaks"],
        serde_json::json!([
            {"minQuantity": 1, "unitPriceCents": 1200},
            {"minQuantity": 10, "unitPriceCents": 1050},
            {"minQuantity": 50, "unitPriceCents": 900}
        ])
    );
}

#[tokio::test]
async fn bad_line_shapes_are_invalid_request() {
    let lines101 = vec![r#"{"productId":"P003","quantity":"1"}"#; 101].join(",");
    let too_many = format!(r#"{{"customerId":"C002","lines":[{lines101}]}}"#);
    let bodies = vec![
        r#"{"customerId":"C002","orderTotal":"10.00","lines":[{"productId":"P003","quantity":"1"}]}"#.to_string(),
        r#"{"customerId":"C002"}"#.to_string(),
        r#"{"customerId":"C002","lines":null}"#.to_string(),
        r#"{"customerId":"C002","lines":[]}"#.to_string(),
        too_many,
        r#"{"customerId":"C002","lines":"x"}"#.to_string(),
        r#"{"customerId":"C002","lines":["x"]}"#.to_string(),
        r#"{"customerId":"C002","lines":[{"productId":"P003","quantity":10}]}"#.to_string(),
        r#"{"customerId":"C002","lines":[{"quantity":"1"}]}"#.to_string(),
        r#"{"customerId":"C002","orderTotal":null,"lines":[{"productId":"P003","quantity":"1"}]}"#.to_string(),
    ];
    for body in bodies {
        let (status, v) = post(&body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(v["error"]["code"], "INVALID_REQUEST", "{body}");
    }
}

#[tokio::test]
async fn one_hundred_lines_are_accepted() {
    let lines = vec![r#"{"productId":"P003","quantity":"1"}"#; 100].join(",");
    let (status, v) = post(&format!(r#"{{"customerId":"C002","lines":[{lines}],"asOfDate":"2026-12-01"}}"#)).await;
    assert_eq!(status, StatusCode::OK);
    let out = v["lines"].as_array().unwrap();
    assert_eq!(out.len(), 100);
    assert_eq!(out[0]["pricedQuantity"], 100);
}

#[tokio::test]
async fn line_errors_come_before_date_and_customer() {
    let (status, v) = post(
        r#"{"customerId":"C002","lines":[{"productId":"P999","quantity":"1"},{"productId":"P001","quantity":"0"}],"asOfDate":"2026-12-01"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "UNKNOWN_PRODUCT");
    assert!(v["error"]["message"].as_str().unwrap().contains("line 1"));
    let (status, v) = post(
        r#"{"customerId":"C999","lines":[{"productId":"P999","quantity":"1"}],"asOfDate":"2026-12-01"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "UNKNOWN_PRODUCT");
    let (status, v) = post(
        r#"{"customerId":"C002","lines":[{"productId":"P001","quantity":"0"}],"asOfDate":"2026-02-30"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "INVALID_QUANTITY");
}

#[test]
fn a_bad_catalogue_file_is_an_error() {
    let dir = std::env::temp_dir().join("wod-rust-bad-catalogue");
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("products.json");
    std::fs::write(&path, "not json").unwrap();
    assert!(load_products(&path).is_err());
    assert!(load_products(&dir.join("missing.json")).is_err());
}

fn keys_in_order(text: &str, keys: &[&str]) {
    let mut from = 0;
    for key in keys {
        let needle = format!("\"{key}\":");
        let at = text[from..].find(&needle).unwrap_or_else(|| panic!("{key} missing or out of order in {text}"));
        from += at + needle.len();
    }
}

#[tokio::test]
async fn line_keys_come_in_documented_order() {
    let (status, text) = post_raw(
        r#"{"customerId":"C002","lines":[{"productId":"P001","quantity":"6"}],"asOfDate":"2026-12-01"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    let start = text.find(r#""lines":[{"#).unwrap() + r#""lines":["#.len();
    let end = start + text[start..].find('}').unwrap();
    let line = &text[start..end];
    keys_in_order(
        line,
        &[
            "productId",
            "productName",
            "quantity",
            "pricedQuantity",
            "unitPriceCents",
            "breakMinQuantity",
            "lineTotalCents",
            "allocatedQuantity",
            "shortQuantity",
        ],
    );
    assert_eq!(line.matches("\":").count(), 9, "{line}");
}

#[tokio::test]
async fn products_carry_stock_in_documented_key_order() {
    let (status, text, _) = send(Request::get("/api/products").body(Body::empty()).unwrap()).await;
    assert_eq!(status, StatusCode::OK);
    assert!(
        text.starts_with(r#"[{"id":"P001","name":""#),
        "{text}"
    );
    let first_end = text.find("}]").unwrap();
    keys_in_order(&text[..first_end], &["id", "name", "availableQuantity", "breaks"]);
    let v: serde_json::Value = serde_json::from_str(&text).unwrap();
    let items = v.as_array().unwrap();
    assert_eq!(items.len(), 6);
    let p006 = items.iter().find(|p| p["id"] == "P006").unwrap();
    assert_eq!(p006["availableQuantity"], 0);
}

#[tokio::test]
async fn cc69_second_line_is_allocated_from_remaining_stock() {
    let (status, text) = post_raw(
        r#"{"customerId":"C002","lines":[{"productId":"P001","quantity":"40"},{"productId":"P001","quantity":"21"}],"asOfDate":"2026-12-01"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    let v: serde_json::Value = serde_json::from_str(&text).unwrap();
    assert_eq!(v["lines"][1]["allocatedQuantity"], 20);
    assert_eq!(v["lines"][1]["shortQuantity"], 1);
    assert!(text.contains(r#""allocatedQuantity":20,"shortQuantity":1"#), "{text}");
}

const PARTIAL_LINES: &str = r#"[{"productId":"P006","quantity":"2"},{"productId":"P001","quantity":"60"}]"#;
const NEW_INVALID_MESSAGE: &str = "Body must be a JSON object with a string customerId, exactly one of a string orderTotal or a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate, and an optional boolean allowPartial (with lines only), and an optional originalLines array of the same shape as lines (with lines only).";

#[tokio::test]
async fn cc79_allow_partial_true_ships_what_is_in_stock() {
    let (status, text) = post_raw(&format!(
        r#"{{"customerId":"C002","lines":{PARTIAL_LINES},"allowPartial":true,"asOfDate":"2026-12-01"}}"#
    ))
    .await;
    assert_eq!(status, StatusCode::OK);
    assert!(text.ends_with(r#""shipTotalCents":54000,"backOrderTotalCents":360000,"originalTotalCents":null,"amendmentDeltaCents":null}"#), "{text}");
}

#[tokio::test]
async fn allow_partial_false_gives_null_amounts_and_release_four_text() {
    let (status, text) = post_raw(&format!(
        r#"{{"customerId":"C002","lines":{PARTIAL_LINES},"allowPartial":false,"asOfDate":"2026-12-01"}}"#
    ))
    .await;
    assert_eq!(status, StatusCode::OK);
    let v: serde_json::Value = serde_json::from_str(&text).unwrap();
    assert!(v["shipTotalCents"].is_null());
    assert!(v["backOrderTotalCents"].is_null());
    assert_eq!(
        v["reasonText"],
        "Held: order exceeds available credit of $3,000.00 by $1,140.00. There is also not enough stock of P006 (2 ordered, 0 available)."
    );
}

#[tokio::test]
async fn bad_allow_partial_is_invalid_request() {
    let bodies = [
        format!(r#"{{"customerId":"C002","lines":{PARTIAL_LINES},"allowPartial":"true"}}"#),
        format!(r#"{{"customerId":"C002","lines":{PARTIAL_LINES},"allowPartial":1}}"#),
        format!(r#"{{"customerId":"C002","lines":{PARTIAL_LINES},"allowPartial":null}}"#),
        r#"{"customerId":"C002","orderTotal":"10.00","allowPartial":true}"#.to_string(),
        r#"{"customerId":"C002","orderTotal":"10.00","allowPartial":false}"#.to_string(),
    ];
    for body in bodies {
        let (status, v) = post(&body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(v["error"]["code"], "INVALID_REQUEST", "{body}");
        assert_eq!(v["error"]["message"], NEW_INVALID_MESSAGE, "{body}");
    }
}

#[tokio::test]
async fn amendment_that_only_reduces_the_order_ends_with_the_two_new_fields() {
    let (status, text) = post_raw(
        r#"{"customerId":"C002","lines":[{"productId":"P005","quantity":"1"}],"originalLines":[{"productId":"P005","quantity":"2"}],"asOfDate":"2026-12-01"}"#,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert!(text.ends_with(r#""originalTotalCents":1000000,"amendmentDeltaCents":-500000}"#), "{text}");
    assert!(text.contains("Approved: the amendment only reduces the order, from $10,000.00 to $5,000.00."), "{text}");
    assert!(text.contains(r#""reasonCode":"AMENDMENT_REDUCES_ORDER""#), "{text}");
}

const ONE_LINE: &str = r#""lines":[{"productId":"P001","quantity":"1"}]"#;

#[tokio::test]
async fn bad_original_lines_shape_is_invalid_request() {
    let fields = [
        r#""originalLines":null"#,
        r#""originalLines":[]"#,
        r#""originalLines":"P001""#,
        r#""originalLines":[{"productId":"P001"}]"#,
        r#""originalLines":[{"productId":"P001","quantity":1}]"#,
        r#""originalLines":[1]"#,
    ];
    for field in fields {
        let body = format!(r#"{{"customerId":"C002",{ONE_LINE},{field}}}"#);
        let (status, v) = post(&body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(v["error"]["code"], "INVALID_REQUEST", "{body}");
        assert_eq!(v["error"]["message"], NEW_INVALID_MESSAGE, "{body}");
    }
}

#[tokio::test]
async fn hundred_and_one_original_lines_is_invalid_request() {
    let element = r#"{"productId":"P001","quantity":"1"}"#;
    let originals = vec![element; 101].join(",");
    let body = format!(r#"{{"customerId":"C002",{ONE_LINE},"originalLines":[{originals}]}}"#);
    let (status, v) = post(&body).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "INVALID_REQUEST");
    assert_eq!(v["error"]["message"], NEW_INVALID_MESSAGE);
}

#[tokio::test]
async fn original_lines_with_order_total_is_invalid_request() {
    let (status, v) = post(
        r#"{"customerId":"C002","orderTotal":"10.00","originalLines":[{"productId":"P001","quantity":"1"}]}"#,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "INVALID_REQUEST");
    assert_eq!(v["error"]["message"], NEW_INVALID_MESSAGE);
}

#[tokio::test]
async fn bad_original_quantity_names_the_original_line() {
    let (status, v) = post(&format!(
        r#"{{"customerId":"C002",{ONE_LINE},"originalLines":[{{"productId":"P001","quantity":"0"}}]}}"#
    ))
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "INVALID_QUANTITY");
    assert!(v["error"]["message"].as_str().unwrap().contains("original line 1"), "{v}");
}

#[tokio::test]
async fn lines_error_comes_before_original_lines_error() {
    let (status, v) = post(
        r#"{"customerId":"C002","lines":[{"productId":"P001","quantity":"0"}],"originalLines":[{"productId":"P001","quantity":"0"}]}"#,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(v["error"]["code"], "INVALID_QUANTITY");
    assert!(!v["error"]["message"].as_str().unwrap().contains("original"), "{v}");
}
