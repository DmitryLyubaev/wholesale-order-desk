use std::path::{Path, PathBuf};
use std::sync::Arc;

use axum::Router;
use axum::body::Body;
use axum::http::{Method, Request, StatusCode, header};
use http_body_util::BodyExt;
use tower::ServiceExt;
use wholesale_order_desk::{OrderStore, api, find_default_data_path, load_customers, load_products};

fn app() -> Router {
    router_with(Arc::new(OrderStore::open_in_memory().unwrap()), false)
}

fn router_with(store: Arc<OrderStore>, allow_reset: bool) -> Router {
    let data = find_default_data_path(Path::new(env!("CARGO_MANIFEST_DIR"))).unwrap();
    let customers = Arc::new(load_customers(&data).unwrap());
    let products = Arc::new(load_products(&data.with_file_name("products.json")).unwrap());
    api::router(customers, products, store, allow_reset, PathBuf::from("no-such-web-dir"))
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
const NEW_INVALID_MESSAGE: &str = "Body must be a JSON object with a string customerId, exactly one of a string orderTotal or a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate, an optional boolean allowPartial (with lines only), and an optional originalLines array of the same shape as lines (with lines only).";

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

// ---- saved orders ----

const INVALID_SAVE: &str = "Body must be a JSON object with a string customerId, a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate and an optional boolean allowPartial.";
const INVALID_AMEND: &str = "Body must be a JSON object with a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate and an optional boolean allowPartial.";

struct Orders {
    app: Router,
}

impl Orders {
    fn with_reset(allow_reset: bool) -> Self {
        Self { app: router_with(Arc::new(OrderStore::open_in_memory().unwrap()), allow_reset) }
    }

    fn new() -> Self {
        Self::with_reset(true)
    }

    async fn call(&self, req: Request<Body>) -> (StatusCode, String) {
        let resp = self.app.clone().oneshot(req).await.unwrap();
        let status = resp.status();
        let bytes = resp.into_body().collect().await.unwrap().to_bytes();
        (status, String::from_utf8(bytes.to_vec()).unwrap())
    }

    async fn post(&self, url: &str, body: &str) -> (StatusCode, String) {
        let req = Request::post(url)
            .header(header::CONTENT_TYPE, "application/json")
            .body(Body::from(body.to_owned()))
            .unwrap();
        self.call(req).await
    }

    async fn reset(&self) -> (StatusCode, String) {
        self.call(Request::post("/api/test/reset").body(Body::empty()).unwrap()).await
    }

    async fn save(&self, lines: &str) -> (StatusCode, String) {
        self.post(
            "/api/orders",
            &format!(r#"{{"customerId":"C002","lines":{lines},"asOfDate":"2026-12-01"}}"#),
        )
        .await
    }

    async fn amend(&self, id: &str, lines: &str) -> (StatusCode, String) {
        self.post(
            &format!("/api/orders/{id}/amendments"),
            &format!(r#"{{"lines":{lines},"asOfDate":"2026-12-01"}}"#),
        )
        .await
    }

    async fn preview(&self, id: &str, lines: &str, allow_partial: bool) -> (StatusCode, String) {
        let partial = if allow_partial { r#","allowPartial":true"# } else { "" };
        self.post(
            &format!("/api/orders/{id}/amendment-checks"),
            &format!(r#"{{"lines":{lines},"asOfDate":"2026-12-01"{partial}}}"#),
        )
        .await
    }

    async fn amend_partial(&self, id: &str, lines: &str) -> (StatusCode, String) {
        self.post(
            &format!("/api/orders/{id}/amendments"),
            &format!(r#"{{"lines":{lines},"asOfDate":"2026-12-01","allowPartial":true}}"#),
        )
        .await
    }

    async fn read(&self, id: &str) -> (StatusCode, String) {
        self.call(Request::get(format!("/api/orders/{id}")).body(Body::empty()).unwrap()).await
    }

    async fn assert_order(&self, id: i64, total: i64, lines: &str) {
        self.assert_stored(id, total, false, lines).await;
    }

    async fn assert_stored(&self, id: i64, total: i64, cancelled: bool, lines: &str) {
        self.assert_read(id, total, cancelled, None, lines).await;
    }

    async fn assert_dispatched(&self, id: i64, total: i64, date: &str, lines: &str) {
        self.assert_read(id, total, false, Some(date), lines).await;
    }

    async fn assert_read(&self, id: i64, total: i64, cancelled: bool, dispatch_date: Option<&str>, lines: &str) {
        let (status, body) = self.read(&id.to_string()).await;
        assert_eq!(status, StatusCode::OK);
        let dispatch_date = dispatch_date.map_or("null".to_string(), |date| format!("\"{date}\""));
        assert_eq!(
            body,
            format!(r#"{{"orderId":{id},"customerId":"C002","orderTotalCents":{total},"cancelled":{cancelled},"dispatchDate":{dispatch_date},"lines":{lines}}}"#)
        );
    }

    async fn dispatch(&self, id: &str, body: &str) -> (StatusCode, String) {
        self.post(&format!("/api/orders/{id}/dispatch"), body).await
    }

    async fn dispatch_on(&self, id: &str, date: &str) -> (StatusCode, String) {
        self.dispatch(id, &format!(r#"{{"asOfDate":"{date}"}}"#)).await
    }

    /// The `balanceOwedCents` of `customer_id` in `GET /api/customers`.
    async fn owed(&self, customer_id: &str) -> i64 {
        let (status, body) = self.call(Request::get("/api/customers").body(Body::empty()).unwrap()).await;
        assert_eq!(status, StatusCode::OK, "{body}");
        let v: serde_json::Value = serde_json::from_str(&body).unwrap();
        v.as_array().unwrap().iter().find(|c| c["id"] == customer_id).unwrap()["balanceOwedCents"].as_i64().unwrap()
    }

    async fn cancel(&self, id: &str, body: &str) -> (StatusCode, String) {
        self.post(&format!("/api/orders/{id}/cancellation"), body).await
    }

    /// Posts with exactly this Content-Type header, or none.
    async fn post_as(&self, url: &str, body: &str, content_type: Option<&str>) -> (StatusCode, String) {
        let mut req = Request::post(url);
        if let Some(value) = content_type {
            req = req.header(header::CONTENT_TYPE, value);
        }
        self.call(req.body(Body::from(body.to_owned())).unwrap()).await
    }

    async fn assert_not_found(&self, id: &str) {
        let (status, body) = self.read(id).await;
        assert_eq!(status, StatusCode::NOT_FOUND, "{id}");
        assert_eq!(error_code(&body), "ORDER_NOT_FOUND");
    }
}

fn lines(product: &str, qty: i64) -> String {
    format!(r#"[{{"productId":"{product}","quantity":"{qty}"}}]"#)
}

fn error_code(body: &str) -> String {
    let v: serde_json::Value = serde_json::from_str(body).unwrap();
    v["error"]["code"].as_str().unwrap().to_string()
}

fn error_message(body: &str) -> String {
    let v: serde_json::Value = serde_json::from_str(body).unwrap();
    v["error"]["message"].as_str().unwrap().to_string()
}

#[tokio::test]
async fn approved_save_is_201_and_reads_back() {
    let o = Orders::new();
    let (status, body) = o.save(&lines("P001", 20)).await;
    assert_eq!(status, StatusCode::CREATED);
    assert!(body.starts_with(r#"{"orderId":1,"saved":true,"result":{"customerId":"C002","#), "{body}");
    o.assert_order(1, 21000, r#"[{"productId":"P001","quantity":20}]"#).await;
}

#[tokio::test]
async fn held_save_is_not_stored() {
    let o = Orders::new();
    let (status, body) = o.save(&lines("P005", 1)).await;
    assert_eq!(status, StatusCode::OK);
    assert!(body.starts_with(r#"{"orderId":null,"saved":false,"#), "{body}");
    o.assert_not_found("1").await;
}

#[tokio::test]
async fn split_lines_stay_split_and_numbers_count() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    let (_, body) = o
        .save(r#"[{"productId":"P001","quantity":"12"},{"productId":"P001","quantity":"8"},{"productId":"P003","quantity":"5"}]"#)
        .await;
    assert!(body.starts_with(r#"{"orderId":2,"saved":true,"#), "{body}");
    o.assert_order(
        2,
        30995,
        r#"[{"productId":"P001","quantity":12},{"productId":"P001","quantity":8},{"productId":"P003","quantity":5}]"#,
    )
    .await;
}

#[tokio::test]
async fn amended_cut_is_saved() {
    let o = Orders::new();
    o.save(&lines("P001", 30)).await;
    let (status, body) = o.amend("1", &lines("P001", 20)).await;
    assert_eq!(status, StatusCode::OK);
    assert!(body.starts_with(r#"{"orderId":1,"saved":true,"result":"#), "{body}");
    o.assert_order(1, 21000, r#"[{"productId":"P001","quantity":20}]"#).await;
}

#[tokio::test]
async fn held_amendment_leaves_the_order() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    let (status, body) = o.amend("1", &lines("P005", 1)).await;
    assert_eq!(status, StatusCode::OK);
    assert!(body.starts_with(r#"{"orderId":1,"saved":false,"result":"#), "{body}");
    o.assert_order(1, 21000, r#"[{"productId":"P001","quantity":20}]"#).await;
}

#[tokio::test]
async fn amendment_validation_order() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    for id in ["1", "9"] {
        let (status, body) = o.amend(id, &lines("P001", 0)).await;
        assert_eq!(status, StatusCode::BAD_REQUEST);
        assert_eq!(error_code(&body), "INVALID_QUANTITY");
    }
    let (status, body) = o
        .post(
            "/api/orders/9/amendments",
            &format!(r#"{{"lines":{},"asOfDate":"2026-02-30"}}"#, lines("P001", 20)),
        )
        .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(error_code(&body), "INVALID_AS_OF_DATE");
    let (status, body) = o.amend("9", &lines("P001", 20)).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert_eq!(error_code(&body), "ORDER_NOT_FOUND");
}

#[tokio::test]
async fn save_errors_store_nothing() {
    let o = Orders::new();
    let (status, body) = o
        .post(
            "/api/orders",
            &format!(r#"{{"customerId":"C999","lines":{},"asOfDate":"2026-12-01"}}"#, lines("P001", 20)),
        )
        .await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert_eq!(error_code(&body), "CUSTOMER_NOT_FOUND");
    let (_, body) = o.save(&lines("P999", 1)).await;
    assert_eq!(error_code(&body), "UNKNOWN_PRODUCT");
    o.assert_not_found("1").await;
}

#[tokio::test]
async fn invalid_save_shapes_are_400_and_store_nothing() {
    let bodies = [
        r#"{"customerId":"C002","orderTotal":"100.00","asOfDate":"2026-12-01"}"#,
        r#"{"customerId":"C002","lines":[{"productId":"P001","quantity":"20"}],"originalLines":[{"productId":"P001","quantity":"20"}]}"#,
        r#"{"customerId":"C002","orderTotal":"100.00","lines":[{"productId":"P001","quantity":"0"}]}"#,
        r#"{"customerId":"C002","orderTotal":"100.00"}"#,
        r#"{"customerId":"C002","asOfDate":"2026-12-01"}"#,
        r#"{"customerId":"C002","orderTotal":"100.00","lines":[{"productId":"P001","quantity":"20"}]}"#,
        "not json",
    ];
    for body in bodies {
        let o = Orders::new();
        let (status, text) = o.post("/api/orders", body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(error_code(&text), "INVALID_REQUEST", "{body}");
        assert_eq!(error_message(&text), INVALID_SAVE, "{body}");
        o.assert_not_found("1").await;
    }
}

#[tokio::test]
async fn invalid_amend_shapes_are_400() {
    let bodies = [
        r#"{"customerId":"C002","lines":[{"productId":"P001","quantity":"20"}]}"#,
        r#"{"lines":[{"productId":"P001","quantity":"20"}],"orderTotal":"100.00"}"#,
        r#"{"lines":[{"productId":"P001","quantity":"20"}],"originalLines":[{"productId":"P001","quantity":"20"}]}"#,
        r#"{"customerId":"C002","lines":[{"productId":"P001","quantity":"0"}]}"#,
        r#"{"asOfDate":"2026-12-01"}"#,
    ];
    for body in bodies {
        let o = Orders::new();
        o.save(&lines("P001", 20)).await;
        let (status, text) = o.post("/api/orders/1/amendments", body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(error_code(&text), "INVALID_REQUEST", "{body}");
        assert_eq!(error_message(&text), INVALID_AMEND, "{body}");
        o.assert_order(1, 21000, r#"[{"productId":"P001","quantity":20}]"#).await;
    }
}

#[tokio::test]
async fn bad_order_numbers_are_404() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    for id in ["0", "0000000001", "abc", "%2B1", "%FF"] {
        o.assert_not_found(id).await;
    }
}

#[tokio::test]
async fn bad_order_numbers_are_404_on_the_amend_route_too() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    for id in ["abc", "0", "%2B1", "%FF"] {
        let (status, body) = o.amend(id, &lines("P001", 20)).await;
        assert_eq!(status, StatusCode::NOT_FOUND, "{id}");
        assert_eq!(error_code(&body), "ORDER_NOT_FOUND", "{id}");
    }
    o.assert_order(1, 21000, r#"[{"productId":"P001","quantity":20}]"#).await;
}

#[tokio::test]
async fn leading_zeros_read_the_order() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    assert_eq!(o.read("001").await.0, StatusCode::OK);
}

#[tokio::test]
async fn reset_is_204_and_empty() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    let (status, body) = o.reset().await;
    assert_eq!(status, StatusCode::NO_CONTENT);
    assert_eq!(body, "");
    o.assert_not_found("1").await;
}

#[tokio::test]
async fn reset_is_404_and_deletes_nothing_without_allow_reset() {
    let o = Orders::with_reset(false);
    assert_eq!(o.save(&lines("P001", 20)).await.0, StatusCode::CREATED);
    let (status, body) = o.reset().await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert_eq!(body, "");
    assert_eq!(o.read("1").await.0, StatusCode::OK);
}

// ---- open orders and cancelling (release 8) ----

const ORDER_CANCELLED: &str = "That order is cancelled.";
const UNSUPPORTED_MEDIA_TYPE: &str = "Content-Type must be application/json.";
const INVALID_CANCEL: &str = "Body must be an empty JSON object.";

fn spec(file: &str) -> serde_json::Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("..").join("spec").join(file);
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

fn assert_error(answer: &(StatusCode, String), status: StatusCode, code: &str, message: Option<&str>) {
    assert_eq!(answer.0, status, "{}", answer.1);
    assert_eq!(error_code(&answer.1), code, "{}", answer.1);
    if let Some(message) = message {
        assert_eq!(error_message(&answer.1), message);
    }
}

/// Runs every step of a scenario in spec/order-scenarios.json, comparing the status and the whole body.
#[tokio::test]
async fn scenarios_end_to_end() {
    let scenarios = spec("order-scenarios.json");
    for id in ["OS-13", "OS-14", "OS-17", "OS-18", "OS-19", "OS-20", "OS-31", "OS-32", "OS-36", "OS-37", "OS-39"] {
        let o = Orders::new();
        let scenario = scenarios["scenarios"].as_array().unwrap().iter().find(|s| s["id"] == id).unwrap();
        for (n, step) in scenario["steps"].as_array().unwrap().iter().enumerate() {
            let order_id = step["orderId"].as_i64().map(|n| n.to_string()).unwrap_or_default();
            let request = step["request"].to_string();
            let as_of = step["asOfDate"].as_str().map(|date| format!(r#"{{"asOfDate":"{date}"}}"#));
            let (status, body) = match step["action"].as_str().unwrap() {
                "save" => o.post("/api/orders", &request).await,
                "amend" => o.post(&format!("/api/orders/{order_id}/amendments"), &request).await,
                "read" => o.read(&order_id).await,
                "cancel" => o.cancel(&order_id, "{}").await,
                "dispatch" => o.dispatch(&order_id, as_of.as_deref().unwrap_or("{}")).await,
                "check" => o.post("/api/credit-checks", &request).await,
                other => panic!("unknown action {other}"),
            };
            let at = format!("{id}.{}", n + 1);
            let expect = &step["expect"];
            assert_eq!(i64::from(status.as_u16()), expect["status"].as_i64().unwrap(), "{at}: {body}");
            if expect.get("body").is_some() {
                let actual: serde_json::Value = serde_json::from_str(&body).unwrap();
                assert_eq!(actual, expect["body"], "{at}");
            } else {
                assert_eq!(error_code(&body), expect["errorCode"].as_str().unwrap(), "{at}");
            }
        }
    }
}

#[tokio::test]
async fn credit_check_counts_open_orders_for_lines_and_original_lines() {
    let o = Orders::new();
    o.save(&lines("P001", 40)).await;
    let held = "Held: not enough stock of P001 (21 ordered, 20 available, 40 on open orders).";
    let p001_21 = lines("P001", 21);
    let p001_20 = lines("P001", 20);
    for body in [
        format!(r#"{{"customerId":"C002","lines":{p001_21},"asOfDate":"2026-12-01"}}"#),
        format!(r#"{{"customerId":"C002","lines":{p001_21},"originalLines":{p001_20},"asOfDate":"2026-12-01"}}"#),
    ] {
        let (status, text) = o.post("/api/credit-checks", &body).await;
        assert_eq!(status, StatusCode::OK);
        let v: serde_json::Value = serde_json::from_str(&text).unwrap();
        assert_eq!(v["availableCreditCents"], 258000, "{body}");
        assert!(v["reasonText"].as_str().unwrap().starts_with(held), "{text}");
    }
    let (_, text) = o
        .post("/api/credit-checks", r#"{"customerId":"C002","orderTotal":"2580.01","asOfDate":"2026-12-01"}"#)
        .await;
    let v: serde_json::Value = serde_json::from_str(&text).unwrap();
    assert_eq!(v["reasonText"], "Held: order exceeds available credit of $2,580.00 ($420.00 on open orders) by $0.01.");
}

#[tokio::test]
async fn a_cancel_answers_the_read_body() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    let (status, body) = o.cancel("1", "{}").await;
    assert_eq!(status, StatusCode::OK);
    assert!(body.starts_with(r#"{"orderId":1,"customerId":"C002","orderTotalCents":"#), "{body}");
    assert_error(&o.cancel("1", "{}").await, StatusCode::CONFLICT, "ORDER_CANCELLED", Some(ORDER_CANCELLED));
    assert_error(&o.amend("1", &lines("P001", 15)).await, StatusCode::CONFLICT, "ORDER_CANCELLED", Some(ORDER_CANCELLED));
    o.assert_stored(1, 21000, true, r#"[{"productId":"P001","quantity":20}]"#).await;
}

#[tokio::test]
async fn a_cancel_body_must_be_an_empty_object() {
    for body in [r#"{"x":1}"#, "[]", "", "null", "not json"] {
        let o = Orders::new();
        o.save(&lines("P001", 20)).await;
        assert_error(&o.cancel("1", body).await, StatusCode::BAD_REQUEST, "INVALID_REQUEST", Some(INVALID_CANCEL));
        // The shape comes before the order number.
        assert_error(&o.cancel("9", body).await, StatusCode::BAD_REQUEST, "INVALID_REQUEST", Some(INVALID_CANCEL));
        o.assert_order(1, 21000, r#"[{"productId":"P001","quantity":20}]"#).await;
    }
}

#[tokio::test]
async fn a_cancel_of_a_bad_or_missing_number_is_404() {
    for id in ["abc", "0", "9", "%FF"] {
        let o = Orders::new();
        o.save(&lines("P001", 20)).await;
        assert_error(&o.cancel(id, "{}").await, StatusCode::NOT_FOUND, "ORDER_NOT_FOUND", None);
        o.assert_order(1, 21000, r#"[{"productId":"P001","quantity":20}]"#).await;
    }
}

/// The url and a valid body of a write route, for order `id`.
fn write_route(route: &str, id: &str) -> (String, String) {
    match route {
        "save" => (
            "/api/orders".to_string(),
            format!(r#"{{"customerId":"C002","lines":{},"asOfDate":"2026-12-01"}}"#, lines("P001", 10)),
        ),
        "amend" => (
            format!("/api/orders/{id}/amendments"),
            format!(r#"{{"lines":{},"asOfDate":"2026-12-01"}}"#, lines("P001", 10)),
        ),
        "preview" => (
            format!("/api/orders/{id}/amendment-checks"),
            format!(r#"{{"lines":{},"asOfDate":"2026-12-01"}}"#, lines("P001", 10)),
        ),
        _ => (format!("/api/orders/{id}/cancellation"), "{}".to_string()),
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 8)]
async fn concurrent_saves_through_the_endpoint_approve_only_one() {
    // Review Focus 2 through the real handler: eight saves of C002 P003 x 100 ($1,999.00) at once,
    // each through its own app and store on one file (as separate processes would). Only reading
    // open orders inside the write transaction keeps all but one held. Three rounds, each on a fresh
    // file, so a regression that reads outside the transaction is caught however the threads fall.
    for round in 0..3 {
        concurrent_save_round(round).await;
    }
}

async fn concurrent_save_round(round: u32) {
    let path = std::env::temp_dir()
        .join(format!("wod-rust-api-concurrent-{}-{round}.db", std::process::id()));
    let _ = std::fs::remove_file(&path);
    let apps: Vec<Router> =
        (0..8).map(|_| router_with(Arc::new(OrderStore::open(&path).unwrap()), false)).collect();
    let start = Arc::new(tokio::sync::Barrier::new(8));
    let tasks: Vec<_> = (0..8)
        .map(|i| {
            let (app, start) = (apps[i].clone(), start.clone());
            tokio::spawn(async move {
                let req = Request::post("/api/orders")
                    .header(header::CONTENT_TYPE, "application/json")
                    .body(Body::from(format!(
                        r#"{{"customerId":"C002","lines":{},"asOfDate":"2026-12-01"}}"#,
                        lines("P003", 100)
                    )))
                    .unwrap();
                start.wait().await;
                let resp = app.oneshot(req).await.unwrap();
                let status = resp.status();
                let bytes = resp.into_body().collect().await.unwrap().to_bytes();
                (status, String::from_utf8(bytes.to_vec()).unwrap())
            })
        })
        .collect();
    let mut answers = Vec::new();
    for task in tasks {
        answers.push(task.await.unwrap());
    }
    let saved: Vec<_> = answers.iter().filter(|(status, _)| *status == StatusCode::CREATED).collect();
    let held: Vec<_> = answers.iter().filter(|(status, _)| *status == StatusCode::OK).collect();
    assert_eq!((saved.len(), held.len()), (1, 7), "{answers:?}");
    assert!(saved[0].1.starts_with(r#"{"orderId":1,"saved":true,"#), "{}", saved[0].1);
    for (_, text) in &held {
        let v: serde_json::Value = serde_json::from_str(text).unwrap();
        assert_eq!(v["saved"], false, "{text}");
        assert_eq!(
            v["result"]["reasonText"],
            "Held: order exceeds available credit of $1,001.00 ($1,999.00 on open orders) by $998.00."
        );
    }
    let read = Request::get("/api/orders/2").body(Body::empty()).unwrap();
    assert_eq!(apps[0].clone().oneshot(read).await.unwrap().status(), StatusCode::NOT_FOUND);
    drop(apps);
    let _ = std::fs::remove_file(&path);
}

#[tokio::test]
async fn other_content_types_are_415_and_change_nothing() {
    for route in ["save", "amend", "preview", "cancel"] {
        for content_type in [
            None,
            Some("text/plain"),
            Some("application/x-www-form-urlencoded"),
            Some("multipart/form-data"),
            Some("application/jsonx"),
            Some("application/json, text/plain"),
        ] {
            let o = Orders::new();
            o.save(&lines("P001", 20)).await;
            let (url, body) = write_route(route, "1");
            let answer = o.post_as(&url, &body, content_type).await;
            assert_eq!(answer.0, StatusCode::UNSUPPORTED_MEDIA_TYPE, "{route} {content_type:?}");
            assert_error(&answer, StatusCode::UNSUPPORTED_MEDIA_TYPE, "UNSUPPORTED_MEDIA_TYPE", Some(UNSUPPORTED_MEDIA_TYPE));
            o.assert_order(1, 21000, r#"[{"productId":"P001","quantity":20}]"#).await;
            o.assert_not_found("2").await;
        }
    }
}

#[tokio::test]
async fn unsupported_media_type_comes_before_the_order_number() {
    let o = Orders::new();
    for route in ["amend", "preview", "cancel"] {
        for id in ["abc", "9"] {
            let (url, body) = write_route(route, id);
            let answer = o.post_as(&url, &body, Some("text/plain")).await;
            assert_error(&answer, StatusCode::UNSUPPORTED_MEDIA_TYPE, "UNSUPPORTED_MEDIA_TYPE", None);
            let answer = o.post_as(&url, "not json", None).await;
            assert_error(&answer, StatusCode::UNSUPPORTED_MEDIA_TYPE, "UNSUPPORTED_MEDIA_TYPE", None);
        }
    }
}

#[tokio::test]
async fn json_content_types_are_accepted() {
    for (route, status) in [
        ("save", StatusCode::CREATED),
        ("amend", StatusCode::OK),
        ("preview", StatusCode::OK),
        ("cancel", StatusCode::OK),
    ] {
        // The media type is the text before the first ';', trimmed, in any case; parameters are not read.
        for content_type in [
            "application/json",
            "Application/JSON",
            "application/json; charset=utf-8",
            "application/json;",
            "application/json ; charset=utf-8",
            "application/json; =x",
        ] {
            let o = Orders::new();
            o.save(&lines("P001", 20)).await;
            let (url, body) = write_route(route, "1");
            let (answer, text) = o.post_as(&url, &body, Some(content_type)).await;
            assert_eq!(answer, status, "{route} {content_type}: {text}");
            let (read, stored) = o.read(if route == "save" { "2" } else { "1" }).await;
            assert_eq!(read, StatusCode::OK);
            let expected = match route {
                "cancel" => r#""cancelled":true"#,
                "preview" => r#""quantity":20"#,
                _ => r#""quantity":10"#,
            };
            assert!(stored.contains(expected), "{route} {content_type}: {stored}");
        }
    }
}

#[tokio::test]
async fn credit_checks_and_reset_need_no_content_type() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    let (status, _) = o
        .post_as("/api/credit-checks", r#"{"customerId":"C002","orderTotal":"10.00"}"#, None)
        .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(o.reset().await.0, StatusCode::NO_CONTENT);
}

// ---- amendment preview (release 9) ----

fn result_of(body: &str) -> serde_json::Value {
    let v: serde_json::Value = serde_json::from_str(body).unwrap();
    v["result"].clone()
}

#[tokio::test]
async fn preview_answers_as_the_amendment_and_writes_nothing() {
    let o = Orders::new();
    o.save(&lines("P001", 55)).await;
    let (status, preview) = o.preview("1", &lines("P001", 58), false).await;
    assert_eq!(status, StatusCode::OK);
    assert!(preview.starts_with(r#"{"orderId":1,"saved":false,"result":"#), "{preview}");
    o.assert_order(1, 49500, r#"[{"productId":"P001","quantity":55}]"#).await;

    let (status, amend) = o.amend("1", &lines("P001", 58)).await;
    assert_eq!(status, StatusCode::OK);
    assert!(amend.starts_with(r#"{"orderId":1,"saved":true,"result":"#), "{amend}");
    assert_eq!(result_of(&amend), result_of(&preview));
}

#[tokio::test]
async fn held_preview_writes_nothing() {
    let o = Orders::new();
    o.save(&lines("P003", 140)).await;
    let (status, text) = o.preview("1", &lines("P003", 160), false).await;
    assert_eq!(status, StatusCode::OK);
    assert!(text.starts_with(r#"{"orderId":1,"saved":false,"result":"#), "{text}");
    assert!(
        text.contains("Held: order exceeds available credit of $3,000.00 by $198.40. The amendment adds $399.80."),
        "{text}"
    );
    o.assert_order(1, 279860, r#"[{"productId":"P003","quantity":140}]"#).await;
}

#[tokio::test]
async fn preview_with_allow_partial_matches_the_amendment() {
    let o = Orders::new();
    o.save(&lines("P001", 40)).await;
    let (status, preview) = o.preview("1", &lines("P001", 61), true).await;
    assert_eq!(status, StatusCode::OK);
    o.assert_order(1, 42000, r#"[{"productId":"P001","quantity":40}]"#).await;
    // Partial allocation really happened: 61 ordered against 60 in stock.
    let result = result_of(&preview);
    assert_eq!(result["lines"][0]["shortQuantity"], 1, "{preview}");
    assert!(result["backOrderTotalCents"].as_i64().is_some_and(|c| c > 0), "{preview}");
    let (status, amend) = o.amend_partial("1", &lines("P001", 61)).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(result_of(&amend), result);
}

#[tokio::test]
async fn preview_invalid_shape_is_400() {
    let bodies = [
        r#"{"customerId":"C002","lines":[{"productId":"P001","quantity":"20"}]}"#,
        r#"{"lines":[{"productId":"P001","quantity":"20"}],"orderTotal":"100.00"}"#,
        r#"{"lines":[{"productId":"P001","quantity":"20"}],"originalLines":[{"productId":"P001","quantity":"20"}]}"#,
        r#"{"asOfDate":"2026-12-01"}"#,
    ];
    for body in bodies {
        let o = Orders::new();
        o.save(&lines("P001", 20)).await;
        let answer = o.post("/api/orders/1/amendment-checks", body).await;
        assert_error(&answer, StatusCode::BAD_REQUEST, "INVALID_REQUEST", Some(INVALID_AMEND));
        o.assert_order(1, 21000, r#"[{"productId":"P001","quantity":20}]"#).await;
    }
}

#[tokio::test]
async fn preview_of_bad_or_missing_number_is_404() {
    for id in ["abc", "0", "9"] {
        let o = Orders::new();
        o.save(&lines("P001", 20)).await;
        assert_error(&o.preview(id, &lines("P001", 15), false).await, StatusCode::NOT_FOUND, "ORDER_NOT_FOUND", None);
    }
}

#[tokio::test]
async fn preview_of_cancelled_order_is_409_and_bad_quantity_still_400() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    o.cancel("1", "{}").await;
    assert_error(
        &o.preview("1", &lines("P001", 15), false).await,
        StatusCode::CONFLICT,
        "ORDER_CANCELLED",
        Some(ORDER_CANCELLED),
    );
    assert_error(&o.preview("1", &lines("P001", 0), false).await, StatusCode::BAD_REQUEST, "INVALID_QUANTITY", None);
    o.assert_stored(1, 21000, true, r#"[{"productId":"P001","quantity":20}]"#).await;
}

/// Rolls the blocking transaction back when dropped, so a failed assertion still releases the lock.
struct Blocker(rusqlite::Connection);

impl Drop for Blocker {
    fn drop(&mut self) {
        let _ = self.0.execute_batch("ROLLBACK");
    }
}

#[tokio::test]
async fn preview_takes_no_write_lock() {
    let path = std::env::temp_dir().join(format!("wod-rust-api-preview-lock-{}.db", std::process::id()));
    let _ = std::fs::remove_file(&path);
    let o = Orders { app: router_with(Arc::new(OrderStore::open(&path).unwrap()), false) };
    o.save(&lines("P001", 20)).await;

    let blocker = Blocker(rusqlite::Connection::open(&path).unwrap());
    blocker.0.execute_batch("BEGIN IMMEDIATE").unwrap();
    // The handler blocks its thread (busy timeout 5 s), so measure rather than wrap in a timeout.
    let started = std::time::Instant::now();
    let (status, body) = o.preview("1", &lines("P001", 15), false).await;
    let elapsed = started.elapsed();
    drop(blocker);
    assert_eq!(status, StatusCode::OK, "{body}");
    assert!(elapsed < std::time::Duration::from_secs(2), "preview took {elapsed:?}");
    drop(o);
    let _ = std::fs::remove_file(&path);
}

fn list_request(customer: &str) -> Request<Body> {
    Request::get(format!("/api/customers/{customer}/orders")).body(Body::empty()).unwrap()
}

#[tokio::test]
async fn list_answers_the_customers_orders_newest_first() {
    let path = std::env::temp_dir().join(format!("wod-rust-api-list-{}.db", std::process::id()));
    let _ = std::fs::remove_file(&path);
    let o = Orders { app: router_with(Arc::new(OrderStore::open(&path).unwrap()), false) };
    assert_eq!(o.save(&lines("P001", 20)).await.0, StatusCode::CREATED);
    // An order from an older file: no date.
    {
        let conn = rusqlite::Connection::open(&path).unwrap();
        conn.execute_batch(
            "INSERT INTO orders (order_id, customer_id, order_total_cents, order_date) VALUES (9, 'C002', 9995, NULL);
             INSERT INTO order_lines VALUES (9, 1, 'P003', 5);",
        )
        .unwrap();
    }
    let (status, body) = o.call(list_request("C002")).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(
        body,
        concat!(
            r#"[{"orderId":1,"orderDate":"2026-12-01","cancelled":false,"dispatchDate":null,"orderTotalCents":21000,"lines":[{"productId":"P001","quantity":20}]},"#,
            r#"{"orderId":9,"orderDate":null,"cancelled":false,"dispatchDate":null,"orderTotalCents":9995,"lines":[{"productId":"P003","quantity":5}]}]"#
        )
    );
    drop(o);
    let _ = std::fs::remove_file(&path);
}

#[tokio::test]
async fn list_of_unknown_customer_is_404() {
    let o = Orders::new();
    for id in ["C099", "c002"] {
        let answer = o.call(list_request(id)).await;
        assert_error(&answer, StatusCode::NOT_FOUND, "CUSTOMER_NOT_FOUND", Some(&format!("No customer with id {id}.")));
    }
}

#[tokio::test]
async fn list_of_customer_with_no_orders_is_empty() {
    let o = Orders::new();
    let (status, body) = o.call(list_request("C003")).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body, "[]");
}

#[tokio::test]
async fn list_takes_no_write_lock() {
    let path = std::env::temp_dir().join(format!("wod-rust-api-list-lock-{}.db", std::process::id()));
    let _ = std::fs::remove_file(&path);
    let o = Orders { app: router_with(Arc::new(OrderStore::open(&path).unwrap()), false) };
    o.save(&lines("P001", 20)).await;

    let blocker = Blocker(rusqlite::Connection::open(&path).unwrap());
    blocker.0.execute_batch("BEGIN IMMEDIATE").unwrap();
    // The handler blocks its thread (busy timeout 5 s), so measure rather than wrap in a timeout.
    let started = std::time::Instant::now();
    let (status, body) = o.call(list_request("C002")).await;
    let elapsed = started.elapsed();
    drop(blocker);
    assert_eq!(status, StatusCode::OK, "{body}");
    assert!(elapsed < std::time::Duration::from_secs(2), "list took {elapsed:?}");
    drop(o);
    let _ = std::fs::remove_file(&path);
}

const ORDER_DISPATCHED: &str = "That order is dispatched.";
const INVALID_DISPATCH: &str = "Body must be a JSON object with an optional string asOfDate.";

#[tokio::test]
async fn dispatch_answers_the_read_body() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    let (status, body) = o.dispatch_on("1", "2026-12-01").await;
    assert_eq!(status, StatusCode::OK, "{body}");
    assert_eq!(
        body,
        r#"{"orderId":1,"customerId":"C002","orderTotalCents":21000,"cancelled":false,"dispatchDate":"2026-12-01","lines":[{"productId":"P001","quantity":20}]}"#
    );
    o.assert_dispatched(1, 21000, "2026-12-01", r#"[{"productId":"P001","quantity":20}]"#).await;
}

#[tokio::test]
async fn dispatch_without_a_date_uses_the_same_default_as_a_save() {
    // Saved long ago, so any default date is on or after the order date.
    let o = Orders::new();
    let body = format!(r#"{{"customerId":"C002","lines":{},"asOfDate":"2020-01-01"}}"#, lines("P001", 20));
    assert_eq!(o.post("/api/orders", &body).await.0, StatusCode::CREATED);
    let (status, body) = o.dispatch("1", "{}").await;
    assert_eq!(status, StatusCode::OK, "{body}");
    let today = wholesale_order_desk::today_utc();
    let today = format!("{:04}-{:02}-{:02}", today.year, today.month, today.day);
    assert!(body.contains(&format!(r#""dispatchDate":"{today}""#)), "{body}");
}

#[tokio::test]
async fn dispatch_validation_order() {
    let o = Orders::new();
    // 415 comes first, whatever the body or the order number.
    assert_error(
        &o.post_as("/api/orders/7/dispatch", "{}", Some("text/plain")).await,
        StatusCode::UNSUPPORTED_MEDIA_TYPE,
        "UNSUPPORTED_MEDIA_TYPE",
        Some(UNSUPPORTED_MEDIA_TYPE),
    );
    assert_error(
        &o.post_as("/api/orders/7/dispatch", "not json", None).await,
        StatusCode::UNSUPPORTED_MEDIA_TYPE,
        "UNSUPPORTED_MEDIA_TYPE",
        None,
    );
    // Then the shape, before the date and the order number.
    for body in ["[]", r#"{"x":1}"#, r#"{"asOfDate":5}"#, r#"{"asOfDate":"2026-12-01","x":1}"#, "", "null", "not json"] {
        assert_error(&o.dispatch("7", body).await, StatusCode::BAD_REQUEST, "INVALID_REQUEST", Some(INVALID_DISPATCH));
    }
    // Then the date, before the order number.
    assert_error(&o.dispatch_on("7", "2026-02-30").await, StatusCode::BAD_REQUEST, "INVALID_AS_OF_DATE", None);
    // Then the order.
    assert_error(&o.dispatch("7", "{}").await, StatusCode::NOT_FOUND, "ORDER_NOT_FOUND", Some("No saved order with that number."));
    for id in ["abc", "0", "%FF"] {
        assert_error(&o.dispatch(id, "{}").await, StatusCode::NOT_FOUND, "ORDER_NOT_FOUND", None);
    }

    // Then the state, the date order and the stock, in that order.
    o.save(&lines("P001", 20)).await; // order 1
    let partial = format!(r#"{{"customerId":"C002","lines":{},"asOfDate":"2026-12-01","allowPartial":true}}"#, lines("P001", 61));
    assert_eq!(o.post("/api/orders", &partial).await.0, StatusCode::CREATED); // order 2
    o.save(&lines("P003", 5)).await; // order 3
    assert_eq!(o.cancel("3", "{}").await.0, StatusCode::OK);

    assert_error(&o.dispatch_on("3", "2026-12-01").await, StatusCode::CONFLICT, "ORDER_CANCELLED", Some(ORDER_CANCELLED));
    assert_error(
        &o.dispatch_on("2", "2026-11-30").await,
        StatusCode::CONFLICT,
        "DISPATCH_BEFORE_ORDER_DATE",
        Some("The dispatch date is before the order date."),
    );
    assert_error(
        &o.dispatch_on("2", "2026-12-01").await,
        StatusCode::CONFLICT,
        "NOT_ENOUGH_STOCK",
        Some("Not enough stock to dispatch order 2: P001 (61 ordered, 60 on hand)."),
    );
    o.assert_order(2, 54900, r#"[{"productId":"P001","quantity":61}]"#).await;

    assert_eq!(o.dispatch_on("1", "2026-12-01").await.0, StatusCode::OK);
    assert_error(&o.dispatch_on("1", "2026-12-01").await, StatusCode::CONFLICT, "ORDER_DISPATCHED", Some(ORDER_DISPATCHED));
}

#[tokio::test]
async fn a_dispatched_order_cannot_be_amended_previewed_cancelled_or_dispatched() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    assert_eq!(o.dispatch_on("1", "2026-12-01").await.0, StatusCode::OK);
    let conflict = |answer: (StatusCode, String)| {
        assert_error(&answer, StatusCode::CONFLICT, "ORDER_DISPATCHED", Some(ORDER_DISPATCHED));
    };
    conflict(o.amend("1", &lines("P001", 25)).await);
    conflict(o.preview("1", &lines("P001", 25), false).await);
    conflict(o.cancel("1", "{}").await);
    conflict(o.dispatch("1", "{}").await);
    // As for a cancelled order, the lines are priced (and a bad quantity refused) before the order is looked at.
    assert_error(&o.amend("1", &lines("P001", 0)).await, StatusCode::BAD_REQUEST, "INVALID_QUANTITY", None);
    o.assert_dispatched(1, 21000, "2026-12-01", r#"[{"productId":"P001","quantity":20}]"#).await;
}

#[tokio::test]
async fn a_cancelled_order_still_answers_cancelled_to_a_dispatch() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    o.cancel("1", "{}").await;
    assert_error(&o.amend("1", &lines("P001", 15)).await, StatusCode::CONFLICT, "ORDER_CANCELLED", Some(ORDER_CANCELLED));
    assert_error(&o.dispatch("1", "{}").await, StatusCode::CONFLICT, "ORDER_CANCELLED", Some(ORDER_CANCELLED));
}

#[tokio::test]
async fn list_shows_the_dispatch_date() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    o.dispatch_on("1", "2026-12-02").await;
    let (status, body) = o.call(list_request("C002")).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(
        body,
        r#"[{"orderId":1,"orderDate":"2026-12-01","cancelled":false,"dispatchDate":"2026-12-02","orderTotalCents":21000,"lines":[{"productId":"P001","quantity":20}]}]"#
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn two_dispatches_cannot_overship_stock() {
    // 40 and 30 of P001 are each within the 60 in the catalogue but not together. Each request goes
    // through its own app and store on one file (as separate processes would), so only reading the
    // dispatched quantities inside the write transaction refuses the second. Three rounds, each on a
    // fresh file.
    for round in 0..3 {
        let path = std::env::temp_dir().join(format!("wod-rust-api-dispatch-{}-{round}.db", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let setup = Orders { app: router_with(Arc::new(OrderStore::open(&path).unwrap()), false) };
        assert_eq!(setup.save(&lines("P001", 40)).await.0, StatusCode::CREATED);
        let partial = format!(r#"{{"customerId":"C002","lines":{},"asOfDate":"2026-12-01","allowPartial":true}}"#, lines("P001", 30));
        assert_eq!(setup.post("/api/orders", &partial).await.0, StatusCode::CREATED);
        let apps: Vec<Router> =
            (0..2).map(|_| router_with(Arc::new(OrderStore::open(&path).unwrap()), false)).collect();
        let start = Arc::new(tokio::sync::Barrier::new(2));
        let tasks: Vec<_> = (0..2)
            .map(|i| {
                let (app, start) = (apps[i].clone(), start.clone());
                tokio::spawn(async move {
                    let req = Request::post(format!("/api/orders/{}/dispatch", i + 1))
                        .header(header::CONTENT_TYPE, "application/json")
                        .body(Body::from(r#"{"asOfDate":"2026-12-01"}"#))
                        .unwrap();
                    start.wait().await;
                    let resp = app.oneshot(req).await.unwrap();
                    let status = resp.status();
                    let bytes = resp.into_body().collect().await.unwrap().to_bytes();
                    (status, String::from_utf8(bytes.to_vec()).unwrap())
                })
            })
            .collect();
        let mut answers = Vec::new();
        for task in tasks {
            answers.push(task.await.unwrap());
        }
        assert_eq!(answers.iter().filter(|(s, _)| *s == StatusCode::OK).count(), 1, "{answers:?}");
        let refused: Vec<_> = answers.iter().filter(|(s, _)| *s == StatusCode::CONFLICT).collect();
        assert_eq!(refused.len(), 1, "{answers:?}");
        assert_eq!(error_code(&refused[0].1), "NOT_ENOUGH_STOCK");
        // Whichever went second is told what the first left: 30 of the 60 are gone, or 40.
        let message = error_message(&refused[0].1);
        assert!(
            message == "Not enough stock to dispatch order 2: P001 (30 ordered, 20 on hand)."
                || message == "Not enough stock to dispatch order 1: P001 (40 ordered, 30 on hand).",
            "{message}"
        );
        drop((setup, apps));
        let _ = std::fs::remove_file(&path);
    }
}

#[tokio::test]
async fn customers_owed_includes_dispatched_orders() {
    let o = Orders::new();
    assert_eq!(o.owed("C002").await, 0);
    o.save(&lines("P001", 20)).await;
    assert_eq!(o.owed("C002").await, 0); // open orders are not owed
    o.dispatch_on("1", "2026-12-01").await;
    assert_eq!(o.owed("C002").await, 21000);
    assert_eq!(o.reset().await.0, StatusCode::NO_CONTENT);
    assert_eq!(o.owed("C002").await, 0);
}

#[tokio::test]
async fn customers_answers_the_same_fields_and_only_owed_moves() {
    let o = Orders::new();
    let get = || Request::get("/api/customers").body(Body::empty()).unwrap();
    let (_, before) = o.call(get()).await;
    o.save(&lines("P001", 20)).await;
    o.dispatch_on("1", "2026-12-01").await;
    let (_, after) = o.call(get()).await;
    // serde_json's Value sorts keys, so the field order is read from the text.
    let first = after.split("},{").next().unwrap();
    let positions: Vec<usize> = ["\"id\"", "\"name\"", "\"creditLimitCents\"", "\"balanceOwedCents\"", "\"pendingPaymentsCents\""]
        .iter()
        .map(|key| first.find(key).unwrap())
        .collect();
    assert!(positions.windows(2).all(|pair| pair[0] < pair[1]), "{first}");
    let (before, after): (serde_json::Value, serde_json::Value) =
        (serde_json::from_str(&before).unwrap(), serde_json::from_str(&after).unwrap());
    let (before, after) = (before.as_array().unwrap(), after.as_array().unwrap());
    assert_eq!(before.len(), after.len());
    for (x, y) in before.iter().zip(after) {
        assert_eq!(y.as_object().unwrap().len(), 5);
        for name in ["id", "name", "creditLimitCents", "pendingPaymentsCents"] {
            assert_eq!(x[name], y[name], "{name}");
        }
        if y["id"] != "C002" {
            assert_eq!(x["balanceOwedCents"], y["balanceOwedCents"]);
        }
    }
}

#[tokio::test]
async fn customers_takes_no_write_lock() {
    let path = std::env::temp_dir().join(format!("wod-rust-api-customers-lock-{}.db", std::process::id()));
    let _ = std::fs::remove_file(&path);
    let o = Orders { app: router_with(Arc::new(OrderStore::open(&path).unwrap()), false) };
    o.save(&lines("P001", 20)).await;

    let blocker = Blocker(rusqlite::Connection::open(&path).unwrap());
    blocker.0.execute_batch("BEGIN IMMEDIATE").unwrap();
    // The handler blocks its thread (busy timeout 5 s), so measure rather than wrap in a timeout.
    let started = std::time::Instant::now();
    let (status, body) = o.call(Request::get("/api/customers").body(Body::empty()).unwrap()).await;
    let elapsed = started.elapsed();
    drop(blocker);
    assert_eq!(status, StatusCode::OK, "{body}");
    assert!(elapsed < std::time::Duration::from_secs(2), "customers took {elapsed:?}");
    drop(o);
    let _ = std::fs::remove_file(&path);
}

#[tokio::test]
async fn a_credit_check_counts_a_dispatched_order_once_as_an_invoice_os31() {
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    o.dispatch_on("1", "2026-12-01").await;
    let (status, text) = o
        .post("/api/credit-checks", r#"{"customerId":"C002","orderTotal":"2800.00","asOfDate":"2026-12-01"}"#)
        .await;
    assert_eq!(status, StatusCode::OK);
    let v: serde_json::Value = serde_json::from_str(&text).unwrap();
    assert_eq!(v["balanceOwedCents"], 21000);
    assert_eq!(v["availableCreditCents"], 279000);
    assert_eq!(v["reasonText"], "Held: order exceeds available credit of $2,790.00 by $10.00.");
}

#[tokio::test]
async fn an_amendment_check_counts_the_dispatched_invoice_once() {
    // Order 1 is dispatched (10.00); order 2 (P003 x 5, 9.95) is open and amended. The amended check
    // goes through the priced check, which must not add the invoice a second time.
    let o = Orders::new();
    o.save(&lines("P001", 20)).await;
    o.save(&lines("P003", 5)).await;
    o.dispatch_on("1", "2026-12-01").await;
    let (status, body) = o.preview("2", &lines("P003", 4), false).await;
    assert_eq!(status, StatusCode::OK, "{body}");
    let result = &serde_json::from_str::<serde_json::Value>(&body).unwrap()["result"];
    assert_eq!(result["balanceOwedCents"], 21000);
    assert_eq!(result["availableCreditCents"], 279000);
}
