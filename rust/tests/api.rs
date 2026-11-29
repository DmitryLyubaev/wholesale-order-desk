use std::path::{Path, PathBuf};
use std::sync::Arc;

use axum::Router;
use axum::body::Body;
use axum::http::{Method, Request, StatusCode, header};
use http_body_util::BodyExt;
use tower::ServiceExt;
use wholesale_order_desk::{api, find_default_data_path, load_customers};

fn app() -> Router {
    let data = find_default_data_path(Path::new(env!("CARGO_MANIFEST_DIR"))).unwrap();
    let customers = Arc::new(load_customers(&data).unwrap());
    api::router(customers, PathBuf::from("no-such-web-dir"))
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
async fn overdue_and_over_limit_gives_fifteen_fields_and_both_reasons() {
    let (status, v) = post(r#"{"customerId":"C001","orderTotal":"2500.01","asOfDate":"2026-12-21"}"#).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(v.as_object().unwrap().len(), 15);
    assert_eq!(v["holdReasons"], serde_json::json!(["OVERDUE_INVOICE", "EXCEEDS_AVAILABLE_CREDIT"]));
}

#[tokio::test]
async fn approve_writes_explicit_null_oldest_overdue_invoice() {
    let (status, v) = post(r#"{"customerId":"C001","orderTotal":"10.00","asOfDate":"2026-12-20"}"#).await;
    assert_eq!(status, StatusCode::OK);
    let o = v.as_object().unwrap();
    assert_eq!(o.len(), 15);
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
