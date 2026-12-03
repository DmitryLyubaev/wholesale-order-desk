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
use crate::pricing::{OrderLineInput, PricingError, Product, price_order};
use crate::rules::{
    Customer, balance_owed_cents, check_amended_order, check_credit, check_priced_order,
    pending_payments_cents,
};

const MAX_LINES: usize = 100;

#[derive(Clone)]
struct AppState {
    customers: Arc<Vec<Customer>>,
    products: Arc<Vec<Product>>,
}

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

async fn list_products(State(state): State<AppState>) -> Response {
    axum::Json(state.products.as_slice()).into_response()
}

async fn list_customers(State(state): State<AppState>) -> Response {
    let items: Vec<CustomerSummary> = state
        .customers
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
async fn create_credit_check(State(state): State<AppState>, body: Bytes) -> Response {
    let invalid = || {
        error(
            StatusCode::BAD_REQUEST,
            "INVALID_REQUEST",
            "Body must be a JSON object with a string customerId, exactly one of a string orderTotal or a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate, and an optional boolean allowPartial (with lines only), and an optional originalLines array of the same shape as lines (with lines only).",
        )
    };
    let Ok(Value::Object(fields)) = serde_json::from_slice::<Value>(body.strip_prefix(&[0xEF, 0xBB, 0xBF][..]).unwrap_or(&body)) else {
        return invalid();
    };
    let Some(Value::String(customer_id)) = fields.get("customerId") else {
        return invalid();
    };
    let (total_field, lines_field) = (fields.get("orderTotal"), fields.get("lines"));
    if total_field.is_some() == lines_field.is_some() {
        return invalid();
    }
    let mut typed_total: Option<&str> = None;
    let mut line_inputs: Option<Vec<OrderLineInput>> = None;
    if let Some(total) = total_field {
        let Value::String(text) = total else {
            return invalid();
        };
        typed_total = Some(text);
    } else if let Some(lines) = lines_field {
        let Some(inputs) = read_lines(lines) else {
            return invalid();
        };
        line_inputs = Some(inputs);
    }
    let mut original_inputs: Option<Vec<OrderLineInput>> = None;
    if let Some(original) = fields.get("originalLines") {
        if total_field.is_some() {
            return invalid();
        }
        let Some(inputs) = read_lines(original) else {
            return invalid();
        };
        original_inputs = Some(inputs);
    }
    if fields.get("asOfDate").is_some_and(|v| !v.is_string()) {
        return invalid();
    }
    let allow_partial = match fields.get("allowPartial") {
        None => false,
        Some(Value::Bool(flag)) if total_field.is_none() => *flag,
        Some(_) => return invalid(),
    };
    let (cents, priced) = if let Some(inputs) = &line_inputs {
        match price_order(&state.products, inputs) {
            Ok(order) => (order.order_total_cents, Some(order)),
            Err(e) => return line_error(e, "line"),
        }
    } else {
        match typed_total.and_then(parse_order_total) {
            Some(c) => (c, None),
            None => {
                return error(
                    StatusCode::BAD_REQUEST,
                    "INVALID_ORDER_TOTAL",
                    "orderTotal must be an amount greater than zero with at most two decimals, e.g. 2500.00.",
                );
            }
        }
    };
    let original = match &original_inputs {
        Some(inputs) => match price_order(&state.products, inputs) {
            Ok(order) => Some(order),
            Err(e) => return line_error(e, "original line"),
        },
        None => None,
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
    let Some(customer) = state.customers.iter().find(|c| &c.id == customer_id) else {
        return error(
            StatusCode::NOT_FOUND,
            "CUSTOMER_NOT_FOUND",
            &format!("No customer with id {customer_id}."),
        );
    };
    let result = match (priced, original) {
        (Some(order), Some(original)) => check_amended_order(
            customer,
            &state.products,
            order,
            original,
            &as_of,
            allow_partial,
        ),
        (Some(order), None) => {
            check_priced_order(customer, &state.products, order, &as_of, allow_partial)
        }
        (None, _) => check_credit(customer, cents, &as_of),
    };
    axum::Json(result).into_response()
}

/// Reads a `lines`-shaped array: 1 to 100 objects with string `productId` and `quantity`.
fn read_lines(value: &Value) -> Option<Vec<OrderLineInput>> {
    let Value::Array(items) = value else {
        return None;
    };
    if items.is_empty() || items.len() > MAX_LINES {
        return None;
    }
    let mut inputs = Vec::with_capacity(items.len());
    for item in items {
        let Value::Object(line) = item else {
            return None;
        };
        let (Some(Value::String(product_id)), Some(Value::String(quantity))) =
            (line.get("productId"), line.get("quantity"))
        else {
            return None;
        };
        inputs.push(OrderLineInput {
            product_id: product_id.clone(),
            quantity: quantity.clone(),
        });
    }
    Some(inputs)
}

/// `which` is "line" or "original line", so the message names the right array.
fn line_error(e: PricingError, which: &str) -> Response {
    match e {
        PricingError::InvalidQuantity { line } => error(
            StatusCode::BAD_REQUEST,
            "INVALID_QUANTITY",
            &format!("Quantity on {which} {line} must be a whole number from 1 to 9999, and lines for the same product must add up to 9999 or less."),
        ),
        PricingError::UnknownProduct { line } => error(
            StatusCode::BAD_REQUEST,
            "UNKNOWN_PRODUCT",
            &format!("The product on {which} {line} is not in the catalogue."),
        ),
        PricingError::OrderTotalTooLarge => error(
            StatusCode::BAD_REQUEST,
            "INVALID_ORDER_TOTAL",
            "The order total must be at most 999999999.99.",
        ),
    }
}

/// Builds the API router. Static files are served from `web_dir` only when it exists.
pub fn router(
    customers: Arc<Vec<Customer>>,
    products: Arc<Vec<Product>>,
    web_dir: PathBuf,
) -> Router {
    let cors = CorsLayer::new()
        .allow_origin([
            HeaderValue::from_static("http://localhost:5101"),
            HeaderValue::from_static("http://localhost:5102"),
        ])
        .allow_methods([Method::GET, Method::POST])
        .allow_headers([header::CONTENT_TYPE]);
    let app = Router::new()
        .route("/api/customers", get(list_customers))
        .route("/api/products", get(list_products))
        .route(
            "/api/credit-checks",
            axum::routing::post(create_credit_check),
        )
        .with_state(AppState {
            customers,
            products,
        });
    let app = if web_dir.is_dir() {
        app.fallback_service(ServeDir::new(web_dir))
    } else {
        app
    };
    app.layer(cors)
}
