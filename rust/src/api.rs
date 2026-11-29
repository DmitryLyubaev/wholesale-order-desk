use std::path::PathBuf;
use std::sync::Arc;

use axum::Router;
use axum::body::Bytes;
use axum::extract::State;
use axum::http::{HeaderValue, Method, StatusCode, header};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use serde::Serialize;
use serde_json::{Value, json};
use tower_http::cors::CorsLayer;
use tower_http::services::ServeDir;

use crate::date::{parse_iso_date, today_utc};
use crate::money::parse_order_total;
use crate::rules::{Customer, balance_owed_cents, check_credit, pending_payments_cents};

type Customers = Arc<Vec<Customer>>;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct CustomerSummary<'a> {
    id: &'a str,
    name: &'a str,
    credit_limit_cents: i64,
    balance_owed_cents: i64,
    pending_payments_cents: i64,
}

fn error(status: StatusCode, code: &str, message: &str) -> Response {
    (
        status,
        axum::Json(json!({ "error": { "code": code, "message": message } })),
    )
        .into_response()
}

async fn list_customers(State(customers): State<Customers>) -> Response {
    let items: Vec<CustomerSummary> = customers
        .iter()
        .map(|c| CustomerSummary {
            id: &c.id,
            name: &c.name,
            credit_limit_cents: c.credit_limit_cents,
            balance_owed_cents: balance_owed_cents(c),
            pending_payments_cents: pending_payments_cents(c),
        })
        .collect();
    axum::Json(items).into_response()
}

/// Takes raw bytes and parses them here, so no extractor rejection can bypass `INVALID_REQUEST`.
async fn create_credit_check(State(customers): State<Customers>, body: Bytes) -> Response {
    let invalid = || {
        error(
            StatusCode::BAD_REQUEST,
            "INVALID_REQUEST",
            "Body must be a JSON object with string fields customerId and orderTotal, and an optional string asOfDate.",
        )
    };
    let Ok(Value::Object(fields)) = serde_json::from_slice::<Value>(body.strip_prefix(&[0xEF, 0xBB, 0xBF][..]).unwrap_or(&body)) else {
        return invalid();
    };
    let (Some(Value::String(customer_id)), Some(Value::String(order_total))) =
        (fields.get("customerId"), fields.get("orderTotal"))
    else {
        return invalid();
    };
    if fields.get("asOfDate").is_some_and(|v| !v.is_string()) {
        return invalid();
    }
    let Some(cents) = parse_order_total(order_total) else {
        return error(
            StatusCode::BAD_REQUEST,
            "INVALID_ORDER_TOTAL",
            "orderTotal must be an amount greater than zero with at most two decimals, e.g. 2500.00.",
        );
    };
    let as_of = match fields.get("asOfDate").and_then(Value::as_str) {
        None => today_utc(),
        Some(text) => match parse_iso_date(text) {
            Some(date) => date,
            None => {
                return error(
                    StatusCode::BAD_REQUEST,
                    "INVALID_AS_OF_DATE",
                    "As-of date must be a real calendar date written YYYY-MM-DD, such as 2026-12-01.",
                );
            }
        },
    };
    let Some(customer) = customers.iter().find(|c| &c.id == customer_id) else {
        return error(
            StatusCode::NOT_FOUND,
            "CUSTOMER_NOT_FOUND",
            &format!("No customer with id {customer_id}."),
        );
    };
    axum::Json(check_credit(customer, cents, &as_of)).into_response()
}

/// Builds the API router. Static files are served from `web_dir` only when it exists.
pub fn router(customers: Arc<Vec<Customer>>, web_dir: PathBuf) -> Router {
    let cors = CorsLayer::new()
        .allow_origin([
            HeaderValue::from_static("http://localhost:5101"),
            HeaderValue::from_static("http://localhost:5102"),
        ])
        .allow_methods([Method::GET, Method::POST])
        .allow_headers([header::CONTENT_TYPE]);
    let app = Router::new()
        .route("/api/customers", get(list_customers))
        .route(
            "/api/credit-checks",
            axum::routing::post(create_credit_check),
        )
        .with_state(customers);
    let app = if web_dir.is_dir() {
        app.fallback_service(ServeDir::new(web_dir))
    } else {
        app
    };
    app.layer(cors)
}
