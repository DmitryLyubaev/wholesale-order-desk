use std::path::PathBuf;
use std::sync::Arc;

use axum::Router;
use axum::body::Bytes;
use axum::extract::rejection::PathRejection;
use axum::extract::{Path, State};
use axum::http::{HeaderMap, HeaderValue, Method, StatusCode, header};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use serde::Serialize;
use serde_json::{Value, json};
use tower_http::cors::CorsLayer;
use tower_http::services::ServeDir;

use crate::date::{IsoDate, parse_iso_date, today_utc};
use crate::money::parse_order_total;
use crate::orders::{CancelOutcome, DispatchOutcome, OrderStore, OrderTransaction, StoredLine, parse_order_id};
use crate::pricing::{OrderLineInput, PricedOrder, PricingError, Product, price_order};
use crate::rules::{
    CreditCheckResult, Customer, balance_owed_cents, check_amended_order, check_credit, check_priced_order,
    pending_payments_cents, with_dispatched_invoices,
};

const MAX_LINES: usize = 100;

#[derive(Clone)]
struct AppState {
    customers: Arc<Vec<Customer>>,
    products: Arc<Vec<Product>>,
    store: Arc<OrderStore>,
    allow_reset: bool,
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

/// Owed includes each customer's dispatched orders, so it is worked out per request, in one read
/// transaction (a single state of the file, no write lock), through the same balance code the checks use.
async fn list_customers(State(state): State<AppState>) -> Response {
    let owed = state.store.in_read_transaction(|tx| {
        state
            .customers
            .iter()
            .map(|c| Ok(balance_owed_cents(&with_dispatched_invoices(c, &tx.open_orders(&c.id, None)?))))
            .collect::<rusqlite::Result<Vec<i64>>>()
    });
    let Ok(owed) = owed else {
        return storage_error();
    };
    let items: Vec<CustomerSummary> = state
        .customers
        .iter()
        .zip(owed)
        .map(|(c, balance_owed_cents)| CustomerSummary {
            id: &c.id,
            name: &c.name,
            credit_limit_cents: c.credit_limit_cents,
            balance_owed_cents,
            pending_payments_cents: pending_payments_cents(c),
        })
        .collect();
    axum::Json(items).into_response()
}

const INVALID_CREDIT_CHECK: &str = "Body must be a JSON object with a string customerId, exactly one of a string orderTotal or a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate, an optional boolean allowPartial (with lines only), and an optional originalLines array of the same shape as lines (with lines only).";
const INVALID_SAVE: &str = "Body must be a JSON object with a string customerId, a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate and an optional boolean allowPartial.";
const INVALID_AMEND: &str = "Body must be a JSON object with a lines array of 1 to 100 objects with string productId and quantity, an optional string asOfDate and an optional boolean allowPartial.";
const INVALID_CANCEL: &str = "Body must be an empty JSON object.";
const INVALID_DISPATCH: &str = "Body must be a JSON object with an optional string asOfDate.";

fn invalid_request(message: &str) -> Response {
    error(StatusCode::BAD_REQUEST, "INVALID_REQUEST", message)
}

fn order_not_found() -> Response {
    error(StatusCode::NOT_FOUND, "ORDER_NOT_FOUND", "No saved order with that number.")
}

fn order_cancelled() -> Response {
    error(StatusCode::CONFLICT, "ORDER_CANCELLED", "That order is cancelled.")
}

fn order_dispatched() -> Response {
    error(StatusCode::CONFLICT, "ORDER_DISPATCHED", "That order is dispatched.")
}

fn unsupported_media_type() -> Response {
    error(
        StatusCode::UNSUPPORTED_MEDIA_TYPE,
        "UNSUPPORTED_MEDIA_TYPE",
        "Content-Type must be application/json.",
    )
}

/// Save, amend, cancel and dispatch take only a body whose media type is `application/json`, in any case and
/// with any parameters (such as `charset`). A missing or unreadable header is not JSON.
fn is_json(headers: &HeaderMap) -> bool {
    headers
        .get(header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .and_then(|text| text.split(';').next())
        .is_some_and(|media_type| media_type.trim().eq_ignore_ascii_case("application/json"))
}

/// An order number that is not valid UTF-8 after percent-decoding is rejected by axum before the
/// handler runs; it is simply not a number, like `abc`.
fn order_number(param: Result<Path<String>, PathRejection>) -> Option<i64> {
    param.ok().and_then(|Path(text)| parse_order_id(&text))
}

fn storage_error() -> Response {
    error(
        StatusCode::INTERNAL_SERVER_ERROR,
        "STORAGE_ERROR",
        "The order store could not be read or written.",
    )
}

/// Parses raw bytes (here, so no extractor rejection can bypass `INVALID_REQUEST`) into a JSON object.
fn read_object(body: &Bytes) -> Option<serde_json::Map<String, Value>> {
    match serde_json::from_slice::<Value>(body.strip_prefix(&[0xEF, 0xBB, 0xBF][..]).unwrap_or(body)) {
        Ok(Value::Object(fields)) => Some(fields),
        _ => None,
    }
}

/// Reads `asOfDate` (a string if present) and `allowPartial` (a boolean if present, only when
/// `partial_allowed`). Returns the partial flag, or `None` when either has the wrong type.
fn read_options(fields: &serde_json::Map<String, Value>, partial_allowed: bool) -> Option<bool> {
    if fields.get("asOfDate").is_some_and(|v| !v.is_string()) {
        return None;
    }
    match fields.get("allowPartial") {
        None => Some(false),
        Some(Value::Bool(flag)) if partial_allowed => Some(*flag),
        Some(_) => None,
    }
}

/// Prices request lines; `which` is "line" or "original line" for the error message.
fn price_lines(
    products: &[Product],
    inputs: &[OrderLineInput],
    which: &str,
) -> Result<PricedOrder, Response> {
    price_order(products, inputs).map_err(|e| line_error(e, which))
}

/// The as-of date of the request (today when absent), or the `INVALID_AS_OF_DATE` response.
fn resolve_as_of(fields: &serde_json::Map<String, Value>) -> Result<IsoDate, Response> {
    match fields.get("asOfDate").and_then(Value::as_str) {
        None => Ok(today_utc()),
        Some(text) => parse_iso_date(text).ok_or_else(|| {
            error(
                StatusCode::BAD_REQUEST,
                "INVALID_AS_OF_DATE",
                "As-of date must be a real calendar date written YYYY-MM-DD, such as 2026-12-01.",
            )
        }),
    }
}

/// `YYYY-MM-DD`, as stored with an order.
fn format_iso_date(date: &IsoDate) -> String {
    format!("{:04}-{:02}-{:02}", date.year, date.month, date.day)
}

/// The customer's saved orders, newest date first; a read transaction, so it takes no write lock.
async fn list_customer_orders(State(state): State<AppState>, Path(customer_id): Path<String>) -> Response {
    if let Err(response) = find_customer(&state.customers, &customer_id) {
        return response;
    }
    match state.store.list_orders(&customer_id) {
        Ok(orders) => axum::Json(orders).into_response(),
        Err(_) => storage_error(),
    }
}

fn find_customer<'a>(customers: &'a [Customer], id: &str) -> Result<&'a Customer, Response> {
    customers.iter().find(|c| c.id == id).ok_or_else(|| {
        error(
            StatusCode::NOT_FOUND,
            "CUSTOMER_NOT_FOUND",
            &format!("No customer with id {id}."),
        )
    })
}

async fn create_credit_check(State(state): State<AppState>, body: Bytes) -> Response {
    let invalid = || invalid_request(INVALID_CREDIT_CHECK);
    let Some(fields) = read_object(&body) else {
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
    let Some(allow_partial) = read_options(&fields, total_field.is_none()) else {
        return invalid();
    };
    let (cents, priced) = if let Some(inputs) = &line_inputs {
        match price_lines(&state.products, inputs, "line") {
            Ok(order) => (order.order_total_cents, Some(order)),
            Err(response) => return response,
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
        Some(inputs) => match price_lines(&state.products, inputs, "original line") {
            Ok(order) => Some(order),
            Err(response) => return response,
        },
        None => None,
    };
    let as_of = match resolve_as_of(&fields) {
        Ok(date) => date,
        Err(response) => return response,
    };
    let customer = match find_customer(&state.customers, customer_id) {
        Ok(c) => c,
        Err(response) => return response,
    };
    // Every open order counts, read without a write transaction; a plain check leaves none out.
    let Ok(open) = state.store.open_orders(&customer.id, None) else {
        return storage_error();
    };
    let result = match (priced, original) {
        (Some(order), Some(original)) => check_amended_order(
            customer,
            &state.products,
            order,
            original,
            &as_of,
            allow_partial,
            &open,
        ),
        (Some(order), None) => {
            check_priced_order(customer, &state.products, order, &as_of, allow_partial, &open)
        }
        (None, _) => check_credit(customer, cents, &as_of, &open),
    };
    axum::Json(result).into_response()
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct OrderOutcome {
    order_id: Option<i64>,
    saved: bool,
    result: CreditCheckResult,
}

/// What is stored for a checked order: one row per request line, in order.
fn stored_lines(result: &CreditCheckResult) -> Vec<StoredLine> {
    result
        .lines
        .as_deref()
        .unwrap_or(&[])
        .iter()
        .map(|l| StoredLine {
            product_id: l.product_id.clone(),
            quantity: i64::from(l.quantity),
        })
        .collect()
}

/// Saves an order: the content type, then the credit check's own validation with the lines form
/// required. Only an approved check is stored.
async fn create_order(State(state): State<AppState>, headers: HeaderMap, body: Bytes) -> Response {
    if !is_json(&headers) {
        return unsupported_media_type();
    }
    let invalid = || invalid_request(INVALID_SAVE);
    let Some(fields) = read_object(&body) else {
        return invalid();
    };
    let Some(Value::String(customer_id)) = fields.get("customerId") else {
        return invalid();
    };
    if fields.contains_key("orderTotal") || fields.contains_key("originalLines") {
        return invalid();
    }
    let Some(inputs) = fields.get("lines").and_then(read_lines) else {
        return invalid();
    };
    let Some(allow_partial) = read_options(&fields, true) else {
        return invalid();
    };
    let order = match price_lines(&state.products, &inputs, "line") {
        Ok(order) => order,
        Err(response) => return response,
    };
    let as_of = match resolve_as_of(&fields) {
        Ok(date) => date,
        Err(response) => return response,
    };
    let customer = match find_customer(&state.customers, customer_id) {
        Ok(c) => c,
        Err(response) => return response,
    };
    // Open orders are read, the check runs and an approved order is written in one write transaction.
    let outcome = state.store.in_write_transaction(|tx| {
        let open = tx.open_orders(&customer.id, None)?;
        let result = check_priced_order(customer, &state.products, order, &as_of, allow_partial, &open);
        let saved = result.decision == "approve";
        let order_id = if saved {
            Some(tx.save(
                &customer.id,
                result.order_total_cents,
                &stored_lines(&result),
                &format_iso_date(&as_of),
            )?)
        } else {
            None
        };
        Ok(OrderOutcome { order_id, saved, result })
    });
    match outcome {
        Ok(outcome) if outcome.saved => (StatusCode::CREATED, axum::Json(outcome)).into_response(),
        Ok(outcome) => axum::Json(outcome).into_response(),
        Err(_) => storage_error(),
    }
}

/// Amends a saved order.
async fn amend_order(
    State(state): State<AppState>,
    order_id: Result<Path<String>, PathRejection>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    amend_or_preview(&state, order_id, &headers, &body, true)
}

/// Checks an amendment exactly as `amend_order` would, and writes nothing: no write lock is taken.
async fn preview_amendment(
    State(state): State<AppState>,
    order_id: Result<Path<String>, PathRejection>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    amend_or_preview(&state, order_id, &headers, &body, false)
}

/// Amends a saved order, or only previews the amendment when `write` is false: content type, shape,
/// lines priced, date, then the order (not stored, cancelled, then dispatched). The stored customer is used and
/// the stored lines, priced, are the original of the amended check, which leaves the order itself out
/// of the open orders.
fn amend_or_preview(
    state: &AppState,
    order_id: Result<Path<String>, PathRejection>,
    headers: &HeaderMap,
    body: &Bytes,
    write: bool,
) -> Response {
    if !is_json(headers) {
        return unsupported_media_type();
    }
    let invalid = || invalid_request(INVALID_AMEND);
    let Some(fields) = read_object(body) else {
        return invalid();
    };
    if ["customerId", "orderTotal", "originalLines"]
        .iter()
        .any(|key| fields.contains_key(*key))
    {
        return invalid();
    }
    let Some(inputs) = fields.get("lines").and_then(read_lines) else {
        return invalid();
    };
    let Some(allow_partial) = read_options(&fields, true) else {
        return invalid();
    };
    let order = match price_lines(&state.products, &inputs, "line") {
        Ok(order) => order,
        Err(response) => return response,
    };
    let as_of = match resolve_as_of(&fields) {
        Ok(date) => date,
        Err(response) => return response,
    };
    let Some(id) = order_number(order_id) else {
        return order_not_found();
    };
    // The order is loaded, open orders read, the check run and an approved amendment written in one
    // transaction, so the original is the order as stored at that moment. A preview reads in a
    // deferred transaction and never writes.
    let work = |tx: &OrderTransaction<'_>| {
        let Some(stored) = tx.load(id)? else {
            return Ok(order_not_found());
        };
        if stored.cancelled {
            return Ok(order_cancelled());
        }
        if stored.dispatch_date.is_some() {
            return Ok(order_dispatched());
        }
        let customer = match find_customer(&state.customers, &stored.customer_id) {
            Ok(c) => c,
            Err(response) => return Ok(response),
        };
        let original_inputs: Vec<OrderLineInput> = stored
            .lines
            .iter()
            .map(|l| OrderLineInput {
                product_id: l.product_id.clone(),
                quantity: l.quantity.to_string(),
            })
            .collect();
        let Ok(original) = price_order(&state.products, &original_inputs) else {
            return Ok(storage_error());
        };
        let open = tx.open_orders(&customer.id, Some(stored.order_id))?;
        let result =
            check_amended_order(customer, &state.products, order, original, &as_of, allow_partial, &open);
        let saved = write && result.decision == "approve";
        if saved {
            tx.replace(stored.order_id, result.order_total_cents, &stored_lines(&result))?;
        }
        Ok(axum::Json(OrderOutcome { order_id: Some(stored.order_id), saved, result }).into_response())
    };
    let answer = if write {
        state.store.in_write_transaction(work)
    } else {
        state.store.in_read_transaction(work)
    };
    answer.unwrap_or_else(|_| storage_error())
}

/// Cancels a saved order: content type, an empty JSON object as the body, the order number, then the
/// order (not stored, already cancelled). Answers the read body of the now cancelled order.
async fn cancel_order(
    State(state): State<AppState>,
    order_id: Result<Path<String>, PathRejection>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    if !is_json(&headers) {
        return unsupported_media_type();
    }
    if !read_object(&body).is_some_and(|fields| fields.is_empty()) {
        return invalid_request(INVALID_CANCEL);
    }
    let Some(id) = order_number(order_id) else {
        return order_not_found();
    };
    match state.store.cancel(id) {
        Ok(CancelOutcome::Cancelled(order)) => axum::Json(order).into_response(),
        Ok(CancelOutcome::NotFound) => order_not_found(),
        Ok(CancelOutcome::AlreadyCancelled) => order_cancelled(),
        Ok(CancelOutcome::Dispatched) => order_dispatched(),
        Err(_) => storage_error(),
    }
}

/// Dispatches a saved order: content type, an object with at most a string `asOfDate`, the date, the
/// order number, then the order's state, date and stock, all inside one write transaction so two
/// dispatches that each fit cannot together ship more than the warehouse holds. Answers the read body.
async fn dispatch_order(
    State(state): State<AppState>,
    order_id: Result<Path<String>, PathRejection>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    if !is_json(&headers) {
        return unsupported_media_type();
    }
    let Some(fields) = read_object(&body) else {
        return invalid_request(INVALID_DISPATCH);
    };
    if fields.keys().any(|key| key != "asOfDate") || fields.get("asOfDate").is_some_and(|v| !v.is_string()) {
        return invalid_request(INVALID_DISPATCH);
    }
    let dispatch_date = match resolve_as_of(&fields) {
        Ok(date) => format_iso_date(&date),
        Err(response) => return response,
    };
    let Some(id) = order_number(order_id) else {
        return order_not_found();
    };
    match state.store.in_write_transaction(|tx| tx.dispatch(id, &dispatch_date, &state.products)) {
        Ok(DispatchOutcome::Dispatched(order)) => axum::Json(order).into_response(),
        Ok(DispatchOutcome::NotFound) => order_not_found(),
        Ok(DispatchOutcome::Cancelled) => order_cancelled(),
        Ok(DispatchOutcome::AlreadyDispatched) => order_dispatched(),
        Ok(DispatchOutcome::BeforeOrderDate) => error(
            StatusCode::CONFLICT,
            "DISPATCH_BEFORE_ORDER_DATE",
            "The dispatch date is before the order date.",
        ),
        Ok(DispatchOutcome::NotEnoughStock(message)) => error(StatusCode::CONFLICT, "NOT_ENOUGH_STOCK", &message),
        Err(_) => storage_error(),
    }
}

async fn read_order(
    State(state): State<AppState>,
    order_id: Result<Path<String>, PathRejection>,
) -> Response {
    let Some(id) = order_number(order_id) else {
        return order_not_found();
    };
    match state.store.load(id) {
        Ok(Some(order)) => axum::Json(order).into_response(),
        Ok(None) => order_not_found(),
        Err(_) => storage_error(),
    }
}

/// Always routed, so the static-file fallback never answers it; only acts with `--allow-reset`.
async fn reset_orders(State(state): State<AppState>) -> Response {
    if !state.allow_reset {
        return StatusCode::NOT_FOUND.into_response();
    }
    match state.store.reset() {
        Ok(()) => StatusCode::NO_CONTENT.into_response(),
        Err(_) => storage_error(),
    }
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
    store: Arc<OrderStore>,
    allow_reset: bool,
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
        .route("/api/customers/{customer_id}/orders", get(list_customer_orders))
        .route("/api/products", get(list_products))
        .route(
            "/api/credit-checks",
            axum::routing::post(create_credit_check),
        )
        .route("/api/orders", axum::routing::post(create_order))
        .route("/api/orders/{order_id}", get(read_order))
        .route(
            "/api/orders/{order_id}/amendments",
            axum::routing::post(amend_order),
        )
        .route(
            "/api/orders/{order_id}/amendment-checks",
            axum::routing::post(preview_amendment),
        )
        .route(
            "/api/orders/{order_id}/cancellation",
            axum::routing::post(cancel_order),
        )
        .route(
            "/api/orders/{order_id}/dispatch",
            axum::routing::post(dispatch_order),
        )
        .route("/api/test/reset", axum::routing::post(reset_orders))
        .with_state(AppState {
            customers,
            products,
            store,
            allow_reset,
        });
    let app = if web_dir.is_dir() {
        app.fallback_service(ServeDir::new(web_dir))
    } else {
        app
    };
    app.layer(cors)
}
