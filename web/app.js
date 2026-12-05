(function () {
  "use strict";

  var BACKENDS = {
    csharp: { label: "C#", host: "localhost:5101", base: "http://localhost:5101" },
    rust: { label: "Rust", host: "localhost:5102", base: "http://localhost:5102" }
  };
  var STORAGE_KEY = "wod.backend";

  // Integer cents -> "$1,234.50" / "-$200.00". Integer arithmetic only.
  function formatMoney(cents) {
    var negative = cents < 0;
    var abs = Math.abs(cents);
    var dollars = Math.floor(abs / 100);
    var rest = abs % 100;
    var digits = String(dollars);
    var grouped = "";
    while (digits.length > 3) {
      grouped = "," + digits.slice(-3) + grouped;
      digits = digits.slice(0, -3);
    }
    grouped = digits + grouped;
    return (negative ? "-" : "") + "$" + grouped + "." + (rest < 10 ? "0" : "") + rest;
  }

  // Local calendar date as YYYY-MM-DD (not toISOString, which is UTC).
  function localDateString(now) {
    var d = now || new Date();
    var y = String(d.getFullYear());
    while (y.length < 4) y = "0" + y;
    var m = d.getMonth() + 1;
    var day = d.getDate();
    return y + "-" + (m < 10 ? "0" : "") + m + "-" + (day < 10 ? "0" : "") + day;
  }

  var INVALID_TOTAL_TEXT = "Enter an amount greater than zero, like 2500.00 (up to two decimals).";
  // Integer cents -> "126.00" (no symbol, no separators). Integer arithmetic only.
  function plainMoney(cents) {
    var negative = cents < 0;
    var abs = Math.abs(cents);
    var rest = abs % 100;
    return (negative ? "-" : "") + String(Math.floor(abs / 100)) + "." + (rest < 10 ? "0" : "") + rest;
  }

  // Catalogue line: "$12.00 · 10+ $10.50 · 50+ $9.00 · 60 available"
  // (first break shows only its price).
  function formatProduct(product) {
    return product.breaks.map(function (b, i) {
      return (i === 0 ? "" : b.minQuantity + "+ ") + formatMoney(b.unitPriceCents);
    }).join(" · ") + " · " + product.availableQuantity + " available";
  }

  // "Ships $X · Back order $Y", or null when the check was not a partial one.
  // The amounts come from the API; the page never computes them.
  function formatShipment(d) {
    if (typeof d.shipTotalCents !== "number" || typeof d.backOrderTotalCents !== "number") return null;
    return "Ships " + formatMoney(d.shipTotalCents) + " · Back order " + formatMoney(d.backOrderTotalCents);
  }

  // "Original $X · Change +$Y", or null when the check had no original lines.
  // The amounts come from the API; the page never computes them.
  function formatAmendment(d) {
    if (typeof d.originalTotalCents !== "number" || typeof d.amendmentDeltaCents !== "number") return null;
    var delta = d.amendmentDeltaCents;
    var change = delta > 0 ? "+" + formatMoney(delta) : formatMoney(delta);
    return "Original " + formatMoney(d.originalTotalCents) + " · Change " + change;
  }

  // Message line after a save or an amendment; outcome is the parsed response.
  function savedMessage(outcome, isAmendment) {
    if (isAmendment) {
      return outcome.saved ? "Order " + outcome.orderId + " amended." : "Not saved: the amendment is held.";
    }
    return outcome.saved ? "Saved as order " + outcome.orderId + "." : "Not saved: the order is held.";
  }

  // Message line for a cancelled order: just cancelled by this page, or already cancelled
  // (loaded, or answered ORDER_CANCELLED by an amend or a cancel).
  function cancelledMessage(orderId, already) {
    return "Order " + orderId + (already ? " is cancelled." : " cancelled.");
  }

  // Message line for a dispatched order: just dispatched by this page, or already dispatched
  // (loaded, or answered ORDER_DISPATCHED by an amend, a preview, a cancel or a dispatch).
  function dispatchedMessage(orderId, already) {
    return "Order " + orderId + (already ? " is dispatched." : " dispatched.");
  }

  // Question asked before Dispatch order sends anything; dispatching cannot be undone.
  function dispatchConfirmMessage(orderId) {
    return "Dispatch order " + orderId + "? It cannot be undone.";
  }

  // Question asked before Cancel order sends anything; cancelling cannot be undone.
  function cancelConfirmMessage(orderId) {
    return "Cancel order " + orderId + "? It cannot be undone.";
  }

  // Message line for an order number that is not stored, as the Delphi form shows it: a valid
  // number (1 to 9 ASCII digits, above 0) by its value ("001" -> "No order 1."), anything
  // else as typed.
  function notFoundMessage(text) {
    var valid = /^[0-9]{1,9}$/.test(text) && Number(text) > 0;
    return "No order " + (valid ? String(Number(text)) : text) + ".";
  }

  // Message line when an amend, a preview, a cancel or a dispatch finds the loaded order
  // cancelled (409 ORDER_CANCELLED), dispatched (409 ORDER_DISPATCHED) or no longer stored (404 ORDER_NOT_FOUND, only after a reset); either
  // ends the amendment. Null for any other answer.
  function orderGoneMessage(orderId, status, err) {
    var code = err && err.code;
    if (status === 409 && code === "ORDER_CANCELLED") return cancelledMessage(orderId, true);
    if (status === 409 && code === "ORDER_DISPATCHED") return dispatchedMessage(orderId, true);
    if (status === 404 && code === "ORDER_NOT_FOUND") return notFoundMessage(String(orderId));
    return null;
  }

  // Message line after Check previews an amendment of a loaded order.
  function previewMessage(orderId) {
    return "Preview of order " + orderId + ": nothing was saved.";
  }

  var MONTH_NAMES = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  var LIST_SEP = " \u00B7 ";

  // "2026-12-03" -> "3 Dec 2026". Only exactly 4 digits, "-", 2 digits, "-", 2 digits (ASCII, no
  // spaces, signs or hex) with month 1-12 and day 1-31 reads as a date; anything else, including
  // null and "", is an em dash. English month names from a fixed list, never the browser locale.
  // The Delphi form applies the same rule.
  function orderDateText(iso) {
    var dash = "\u2014";
    if (typeof iso !== "string" || !/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(iso)) return dash;
    var month = parseInt(iso.substr(5, 2), 10);
    var day = parseInt(iso.substr(8, 2), 10);
    if (month < 1 || month > 12 || day < 1 || day > 31) return dash;
    return day + " " + MONTH_NAMES[month - 1] + " " + iso.substr(0, 4);
  }

  // The first two lines as "P001 x 58, P003 x 5" (U+00D7), then " +k more" for the rest.
  function savedLinesText(orderLines) {
    var shown = orderLines.slice(0, 2).map(function (l) {
      return l.productId + " \u00D7 " + l.quantity;
    }).join(", ");
    if (orderLines.length > 2) shown += " +" + (orderLines.length - 2) + " more";
    return shown;
  }

  // State word of a listed order: cancelled, dispatched (it has a dispatch date) or open.
  function orderStateText(order) {
    if (order.cancelled) return "cancelled";
    return typeof order.dispatchDate === "string" ? "dispatched" : "open";
  }

  // One item of the Saved orders drop-down:
  // "3 . 3 Dec 2026 . open . $199.90 . P003 x 10" (U+00B7 between the parts).
  function savedOrderText(order) {
    return [String(order.orderId), orderDateText(order.orderDate), orderStateText(order),
      formatMoney(order.orderTotalCents), savedLinesText(order.lines)].join(LIST_SEP);
  }

  var PICK_SAVED_TEXT = "Pick a saved order";
  var NO_SAVED_TEXT = "No saved orders";
  var SAVED_UNAVAILABLE_TEXT = "Saved orders unavailable";

  var INVALID_QUANTITY_TEXT =
    "Enter a whole quantity from 1 to 9999. Lines for the same product must add up to 9999 or less.";
  var INVALID_DATE_TEXT = "Enter a valid date (YYYY-MM-DD).";

  // Error text for a non-success response; err is body.error or undefined.
  function errorText(status, err) {
    if (status === 400 && err && err.code === "INVALID_ORDER_TOTAL") return INVALID_TOTAL_TEXT;
    if (status === 400 && err && err.code === "INVALID_AS_OF_DATE") return INVALID_DATE_TEXT;
    if (status === 400 && err && err.code === "INVALID_QUANTITY") {
      var inOriginal = typeof err.message === "string" && err.message.indexOf("original line") !== -1;
      return (inOriginal ? "In the original order: " : "") + INVALID_QUANTITY_TEXT;
    }
    if (err && err.message) return err.message;
    return "Request failed (HTTP " + status + ")";
  }

  if (typeof document === "undefined") {
    // Loaded by Node for an ad hoc check of the pure functions.
    module.exports = {
      formatMoney: formatMoney, plainMoney: plainMoney, formatProduct: formatProduct,
      formatShipment: formatShipment, formatAmendment: formatAmendment, savedMessage: savedMessage,
      cancelledMessage: cancelledMessage, cancelConfirmMessage: cancelConfirmMessage,
      dispatchedMessage: dispatchedMessage, dispatchConfirmMessage: dispatchConfirmMessage,
      notFoundMessage: notFoundMessage, orderDateText: orderDateText, savedOrderText: savedOrderText,
      orderGoneMessage: orderGoneMessage, previewMessage: previewMessage, localDateString: localDateString, errorText: errorText
    };
    return;
  }

  function loadBackend() {
    try {
      var v = window.localStorage.getItem(STORAGE_KEY);
      if (v === "csharp" || v === "rust") return v;
    } catch (e) { /* storage unavailable */ }
    return "csharp";
  }

  function saveBackend(value) {
    try { window.localStorage.setItem(STORAGE_KEY, value); } catch (e) { /* ignore */ }
  }

  var backend = loadBackend();
  var customers = [];
  var products = [];
  var lines = [];      // { productId, name, quantity } - quantity exactly as typed
  var priced = null;   // response lines from the last Check, or null
  var computedTotal = "";
  var originalLines = null; // [{ productId, quantity }] while amending, else null
  var loadedOrderId = 0; // saved order being amended, else 0
  var changeToken = 0; // bumped whenever the result is cleared
  var loadToken = 0;

  var els = {
    customer: document.getElementById("customer"),
    savedOrders: document.getElementById("saved-orders"),
    summary: document.getElementById("summary"),
    product: document.getElementById("product"),
    breaks: document.getElementById("breaks"),
    qty: document.getElementById("qty"),
    add: document.getElementById("add"),
    linesTable: document.getElementById("lines"),
    linesBody: document.getElementById("lines-body"),
    total: document.getElementById("total"),
    partial: document.getElementById("partial"),
    shipment: document.getElementById("shipment"),
    amendment: document.getElementById("amendment"),
    amend: document.getElementById("amend"),
    amending: document.getElementById("amending"),
    save: document.getElementById("save"),
    orderNumber: document.getElementById("order-number"),
    loadOrder: document.getElementById("load-order"),
    cancelOrder: document.getElementById("cancel-order"),
    dispatchOrder: document.getElementById("dispatch-order"),
    saved: document.getElementById("saved"),
    asOf: document.getElementById("asOf"),
    check: document.getElementById("check"),
    form: document.getElementById("form"),
    controls: document.getElementById("controls"),
    error: document.getElementById("error"),
    result: document.getElementById("result"),
    available: document.getElementById("available"),
    decision: document.getElementById("decision"),
    reason: document.getElementById("reason"),
    answered: document.getElementById("answered"),
    buttons: document.querySelectorAll(".switch button")
  };

  function notReachable(key) {
    var b = BACKENDS[key];
    return b.label + " backend not reachable at " + b.base;
  }

  function showError(text) {
    els.error.textContent = text;
    els.error.hidden = !text;
  }

  var productsError = "";  // product-list load failure; stays visible until products load
  var customersError = ""; // customer-list load failure, for Load order's refusal

  function clearResult() {
    changeToken++;
    els.result.hidden = true;
    els.shipment.hidden = true;
    els.shipment.textContent = "";
    els.amendment.hidden = true;
    els.amendment.textContent = "";
    els.saved.textContent = "";
    els.saved.hidden = true;
    showError(productsError);
    if (priced || computedTotal) {
      priced = null;
      computedTotal = "";
      renderLines();
    }
  }

  function showSaved(text) {
    els.saved.textContent = text;
    els.saved.hidden = !text;
  }

  // Save needs lines, and either a loaded order or no amendment at all
  // (a manual amendment from the Amend button cannot be saved). Cancel order and Dispatch order
  // need a loaded order. With a saved order loaded, Check previews the amendment (nothing is saved) and is
  // available exactly when Save amendment is, because a plain check would count the loaded
  // order itself as open.
  function updateButtons() {
    els.save.textContent = loadedOrderId > 0 ? "Save amendment" : "Save order";
    els.save.disabled = busy || lines.length === 0 || (!!originalLines && loadedOrderId === 0);
    els.check.disabled = busy || customers.length === 0 || (loadedOrderId > 0 && els.save.disabled);
    els.cancelOrder.disabled = busy || loadedOrderId === 0;
    els.dispatchOrder.disabled = els.cancelOrder.disabled;
  }

  function updateAmendButton() {
    els.amend.disabled = !originalLines && lines.length === 0;
    updateButtons();
  }

  function cancelAmendment() {
    originalLines = null;
    loadedOrderId = 0;
    els.amending.textContent = "";
    els.amend.textContent = "Start amendment";
    updateAmendButton();
  }

  // Loads a saved order (after Load order, Save order or a saved amendment) for amendment:
  // its stored lines ([{ productId, quantity }]) are the original.
  function loadOrderForAmendment(orderId, stored) {
    originalLines = stored.map(function (l) { return { productId: l.productId, quantity: String(l.quantity) }; });
    loadedOrderId = orderId;
    els.amending.textContent = "Amending order " + orderId + " (" + stored.length +
      (stored.length === 1 ? " line)" : " lines)");
    els.amend.textContent = "Cancel amendment";
    updateAmendButton();
  }

  function toggleAmendment() {
    if (originalLines) {
      cancelAmendment();
    } else {
      originalLines = lines.map(function (l) { return { productId: l.productId, quantity: l.quantity }; });
      els.amending.textContent = "Amending an order of " + originalLines.length +
        (originalLines.length === 1 ? " line" : " lines");
      els.amend.textContent = "Cancel amendment";
      updateAmendButton();
    }
    clearResult();
  }

  function cell(tr, text) {
    var td = document.createElement("td");
    td.textContent = text;
    tr.appendChild(td);
  }

  function renderLines() {
    els.linesBody.textContent = "";
    lines.forEach(function (l, i) {
      var tr = document.createElement("tr");
      var p = priced && priced[i];
      cell(tr, l.productId + " " + l.name);
      cell(tr, l.quantity);
      cell(tr, p ? String(p.pricedQuantity) : "");
      cell(tr, p ? formatMoney(p.unitPriceCents) : "");
      cell(tr, p ? p.breakMinQuantity + "+" : "");
      cell(tr, p ? formatMoney(p.lineTotalCents) : "");
      cell(tr, p ? String(p.allocatedQuantity) : "");
      cell(tr, p ? String(p.shortQuantity) : "");
      var td = document.createElement("td");
      var rm = document.createElement("button");
      rm.type = "button";
      rm.textContent = "Remove";
      rm.setAttribute("aria-label", "Remove line " + (i + 1));
      rm.addEventListener("click", function () {
        lines.splice(i, 1);
        clearResult();
        renderLines();
      });
      td.appendChild(rm);
      tr.appendChild(td);
      els.linesBody.appendChild(tr);
    });
    els.linesTable.hidden = lines.length === 0;
    els.partial.disabled = lines.length === 0;
    updateAmendButton();
    if (lines.length === 0) els.partial.checked = false;
    var wasReadOnly = els.total.readOnly;
    els.total.readOnly = lines.length > 0;
    if (lines.length > 0) els.total.value = computedTotal;
    else if (wasReadOnly) els.total.value = "";
  }

  function selectedProduct() {
    for (var i = 0; i < products.length; i++) {
      if (products[i].id === els.product.value) return products[i];
    }
    return null;
  }

  function renderBreaks() {
    var p = selectedProduct();
    els.breaks.textContent = p ? formatProduct(p) : "";
    els.add.disabled = !p;
  }

  function loadProducts() {
    var token = loadToken;
    var used = backend;
    var previous = els.product.value;
    products = [];
    if (productsError && els.error.textContent === productsError) showError("");
    productsError = "";
    els.product.textContent = "";
    renderBreaks();

    fetch(BACKENDS[used].base + "/api/products")
      .then(function (r) {
        if (token !== loadToken) return null;
        if (!r.ok) { productsFailed("Request failed (HTTP " + r.status + ")"); return null; }
        return r.json().catch(function () {
          productsFailed("Request failed (HTTP " + r.status + ")");
          return null;
        });
      })
      .then(function (list) {
        if (token !== loadToken || !Array.isArray(list)) return;
        products = list;
        list.forEach(function (p) {
          var opt = document.createElement("option");
          opt.value = p.id;
          opt.textContent = p.id + " " + p.name;
          els.product.appendChild(opt);
        });
        if (previous) els.product.value = previous;
        if (!els.product.value && list.length) els.product.value = list[0].id;
        renderBreaks();
      }, function () {
        if (token !== loadToken) return;
        productsFailed(notReachable(used));
      });
  }

  function productsFailed(text) {
    productsError = text;
    showError(text);
  }

  function renderSwitch() {
    Array.prototype.forEach.call(els.buttons, function (btn) {
      btn.setAttribute("aria-pressed", String(btn.dataset.backend === backend));
    });
  }

  function selectedCustomer() {
    for (var i = 0; i < customers.length; i++) {
      if (customers[i].id === els.customer.value) return customers[i];
    }
    return null;
  }

  function renderSummary() {
    var c = selectedCustomer();
    if (!c) { els.summary.textContent = ""; return; }
    els.summary.textContent =
      "Limit " + formatMoney(c.creditLimitCents) +
      "  Owed " + formatMoney(c.balanceOwedCents) +
      "\nPending payments " + formatMoney(c.pendingPaymentsCents) + " (not counted)";
  }

  var busy = false;
  var lockCount = 0; // requests that hold the page; busy is true while any does
  var savedOrdersToken = 0; // bumped by every refresh, so only the latest answer is shown

  // Save order, Save amendment, Cancel order, Dispatch order, Load order and the preview (Check with an order
  // loaded) block the page until their answer
  // has been handled, as the Delphi form does during the call: every input and button is
  // disabled (the form's fieldset and the backend switch), so the answer always applies to the
  // screen it was sent from.
  // A counter, not a flag: overlapping requests (a list request and a Load answer) each hold the
  // lock, and the page unlocks only when the last one lets go.
  function holdBusy(on) {
    lockCount = Math.max(0, lockCount + (on ? 1 : -1));
    busy = lockCount > 0;
  }

  function blockPage(on) {
    holdBusy(on);
    els.controls.disabled = busy;
    Array.prototype.forEach.call(els.buttons, function (b) { b.disabled = busy; });
    updateButtons();
  }

  function loadCustomers() {
    var token = ++loadToken;
    var used = backend;
    var previous = els.customer.value;
    clearResult();
    customers = [];
    customersError = "";
    els.customer.textContent = "";
    els.summary.textContent = "";
    showSavedOrders(null);
    updateButtons();
    loadProducts();

    fetch(BACKENDS[used].base + "/api/customers")
      .then(function (r) {
        if (token !== loadToken) return null;
        if (!r.ok) { customersFailed("Request failed (HTTP " + r.status + ")"); return null; }
        return r.json().catch(function () {
          customersFailed("Request failed (HTTP " + r.status + ")");
          return null;
        });
      })
      .then(function (list) {
        if (token !== loadToken || !Array.isArray(list)) return;
        customers = list;
        list.forEach(function (c) {
          var opt = document.createElement("option");
          opt.value = c.id;
          opt.textContent = c.name + " (" + c.id + ")";
          els.customer.appendChild(opt);
        });
        if (previous) els.customer.value = previous;
        if (!els.customer.value && list.length) els.customer.value = list[0].id;
        renderSummary();
        updateButtons();
        refreshSavedOrders();
      }, function () {
        if (token !== loadToken) return;
        customersFailed(notReachable(used));
      });
  }

  // Fetches /api/customers again for the Owed figure (after a dispatch) and keeps the selected
  // customer and everything else on the screen. A failed or stale answer changes nothing.
  function refreshCustomers() {
    var used = backend;
    var token = loadToken;
    blockPage(true);
    fetch(BACKENDS[used].base + "/api/customers")
      .then(function (r) {
        if (!r.ok) return null;
        return r.json().catch(function () { return null; });
      })
      .then(function (list) {
        blockPage(false);
        if (token !== loadToken || used !== backend || !Array.isArray(list)) return;
        customers = list;
        renderSummary();
      }, function () { blockPage(false); });
  }

  // Fills the Saved orders drop-down: a non-empty list shows the prompt and the orders; an empty
  // list (or null, nothing to show) the disabled "No saved orders"; unavailable the disabled
  // "Saved orders unavailable". The drop-down always ends on its first option.
  function showSavedOrders(list, unavailable) {
    els.savedOrders.textContent = "";
    function add(value, text) {
      var opt = document.createElement("option");
      opt.value = value;
      opt.textContent = text;
      els.savedOrders.appendChild(opt);
    }
    if (unavailable) {
      add("", SAVED_UNAVAILABLE_TEXT);
    } else if (!list || list.length === 0) {
      add("", NO_SAVED_TEXT);
    } else {
      add("", PICK_SAVED_TEXT);
      list.forEach(function (o) { add(String(o.orderId), savedOrderText(o)); });
    }
    els.savedOrders.selectedIndex = 0;
    els.savedOrders.disabled = !!unavailable || !list || list.length === 0;
  }

  // Fetches the selected customer's saved orders (an order request: the page is locked until
  // the answer is handled). Any failure - not 200, unreachable, not a list - shows
  // "Saved orders unavailable" and changes nothing else.
  function refreshSavedOrders() {
    var used = backend;
    var customerId = els.customer.value;
    var token = ++savedOrdersToken;
    if (!customerId) { showSavedOrders(null); return; }
    blockPage(true);

    function finish(list) {
      // Only the latest request shows its answer; every request lets go of its own lock.
      if (token === savedOrdersToken) showSavedOrders(list, !list);
      blockPage(false);
    }
    fetch(BACKENDS[used].base + "/api/customers/" + encodeURIComponent(customerId) + "/orders")
      .then(function (r) {
        if (r.status !== 200) return null;
        return r.json().catch(function () { return null; });
      })
      .then(function (list) { finish(Array.isArray(list) ? list : null); },
        function () { finish(null); });
  }

  function customersFailed(text) {
    customersError = text;
    showError(text);
  }

  function showResult(d, used) {
    els.available.textContent = formatMoney(d.availableCreditCents);
    els.decision.textContent = d.decision.toUpperCase();
    els.decision.className = "decision " + (d.decision === "approve" ? "approve" : "hold");
    els.reason.textContent = d.reasonText;
    var shipment = formatShipment(d);
    els.shipment.textContent = shipment || "";
    els.shipment.hidden = !shipment;
    var amendment = formatAmendment(d);
    els.amendment.textContent = amendment || "";
    els.amendment.hidden = !amendment;
    if (Array.isArray(d.lines) && d.lines.length === lines.length) {
      priced = d.lines;
      computedTotal = plainMoney(d.orderTotalCents);
      renderLines();
    }
    els.answered.textContent =
      "Answered by " + BACKENDS[used].label + " (" + BACKENDS[used].host + ")";
    els.result.hidden = false;
  }

  // Body of a save, an amendment or an amendment preview; customerId is empty for the latter two.
  function orderPayload(customerId) {
    var payload = {};
    if (customerId) payload.customerId = customerId;
    payload.lines = lines.map(function (l) { return { productId: l.productId, quantity: l.quantity }; });
    if (els.partial.checked) payload.allowPartial = true;
    payload.asOfDate = els.asOf.value;
    return payload;
  }

  function runSave() {
    var used = backend;
    var customerId = els.customer.value;
    var orderId = loadedOrderId;
    var isAmendment = orderId > 0;
    if (busy || els.save.disabled || (!isAmendment && !customerId)) return;
    clearResult();
    blockPage(true);

    var payload = orderPayload(isAmendment ? "" : customerId);

    var url = BACKENDS[used].base + "/api/orders" + (isAmendment ? "/" + orderId + "/amendments" : "");
    fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload)
    })
      .then(function (r) {
        return r.json().catch(function () { return null; }).then(function (body) {
          return { status: r.status, body: body };
        });
      })
      .then(function (res) {
        blockPage(false);
        var b = res.body;
        var gone = isAmendment ? orderGoneMessage(orderId, res.status, b && b.error) : null;
        if ((res.status === 200 || res.status === 201) && b && typeof b.saved === "boolean" && b.result) {
          showResult(b.result, used);
          if (isAmendment) b.orderId = orderId;
          // A saved order or amendment stays loaded, with the saved lines as the new original.
          if (b.saved) loadOrderForAmendment(b.orderId, b.result.lines);
          showSaved(savedMessage(b, isAmendment));
          if (b.saved) refreshSavedOrders();
        } else if (gone) {
          showSaved(gone);
          cancelAmendment();
        } else {
          showError(errorText(res.status, b && b.error));
        }
      }, function () {
        blockPage(false);
        showError(notReachable(used));
      });
  }

  // Cancels the loaded order after the clerk confirms; declining changes nothing. Success, or
  // an answer that the order is already cancelled or gone, ends the amendment; the customer
  // and lines stay.
  function runCancel() {
    var used = backend;
    var orderId = loadedOrderId;
    if (busy || orderId === 0) return;
    if (!window.confirm(cancelConfirmMessage(orderId))) return;
    clearResult();
    blockPage(true);

    fetch(BACKENDS[used].base + "/api/orders/" + orderId + "/cancellation", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: "{}"
    })
      .then(function (r) {
        return r.json().catch(function () { return null; }).then(function (body) {
          return { status: r.status, body: body };
        });
      })
      .then(function (res) {
        blockPage(false);
        var b = res.body;
        var gone = orderGoneMessage(orderId, res.status, b && b.error);
        if (res.status === 200 && b && b.cancelled === true) {
          showSaved(cancelledMessage(orderId, false));
          cancelAmendment();
          refreshSavedOrders();
        } else if (gone) {
          showSaved(gone);
          cancelAmendment();
          refreshSavedOrders();
        } else {
          showError(errorText(res.status, b && b.error));
        }
      }, function () {
        blockPage(false);
        showError(notReachable(used));
      });
  }

  // Fills the screen's lines from an order's read body (lines: [{ productId, quantity }]).
  function fillLines(orderLines) {
    lines = orderLines.map(function (l) {
      return { productId: l.productId, name: productName(l.productId), quantity: String(l.quantity) };
    });
    renderLines();
  }

  // Dispatches the loaded order, on the page's as-of date, after the clerk confirms; declining
  // sends nothing. Success refills the lines from the answer and ends the amendment; an answer
  // that the order is cancelled, dispatched or gone ends it too; any other error keeps the order
  // loaded. Owed and the saved orders are fetched again.
  function runDispatch() {
    var used = backend;
    var orderId = loadedOrderId;
    if (busy || orderId === 0) return;
    if (!window.confirm(dispatchConfirmMessage(orderId))) return;
    var asOfDate = els.asOf.value;
    clearResult();
    blockPage(true);

    fetch(BACKENDS[used].base + "/api/orders/" + orderId + "/dispatch", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ asOfDate: asOfDate })
    })
      .then(function (r) {
        return r.json().catch(function () { return null; }).then(function (body) {
          return { status: r.status, body: body };
        });
      })
      .then(function (res) {
        blockPage(false);
        var b = res.body;
        var gone = orderGoneMessage(orderId, res.status, b && b.error);
        if (res.status === 200 && b && Array.isArray(b.lines) && typeof b.dispatchDate === "string") {
          fillLines(b.lines);
          showSaved(dispatchedMessage(orderId, false));
          cancelAmendment();
          refreshCustomers();
          refreshSavedOrders();
        } else if (gone) {
          showSaved(gone);
          cancelAmendment();
          refreshCustomers();
          refreshSavedOrders();
        } else {
          showError(errorText(res.status, b && b.error));
        }
      }, function () {
        blockPage(false);
        showError(notReachable(used));
      });
  }

  function productName(id) {
    for (var i = 0; i < products.length; i++) {
      if (products[i].id === id) return products[i].name;
    }
    return "";
  }

  // True when the stored customer and every stored product are in the loaded catalogue.
  function orderDataAvailable(order) {
    var known = customers.some(function (c) { return c.id === order.customerId; });
    return known && order.lines.every(function (l) {
      return products.some(function (p) { return p.id === l.productId; });
    });
  }

  function runLoad() {
    var used = backend;
    var text = els.orderNumber.value;
    if (busy) return;
    clearResult();
    if (text === "") { showSaved(notFoundMessage(text)); return; }
    blockPage(true);

    fetch(BACKENDS[used].base + "/api/orders/" + encodeURIComponent(text))
      .then(function (r) {
        return r.json().catch(function () { return null; }).then(function (body) {
          return { status: r.status, body: body };
        });
      })
      .then(function (res) {
        blockPage(false);
        var b = res.body;
        if (res.status === 200 && b && Array.isArray(b.lines) && typeof b.orderId === "number") {
          // Without a loaded catalogue every order would look like it refers to missing
          // data; say why the catalogue is missing instead.
          if (customers.length === 0 || products.length === 0) {
            showError(productsError || customersError || notReachable(used));
            return;
          }
          if (!orderDataAvailable(b)) {
            showSaved("Cannot load order " + b.orderId + ": it refers to data that is no longer available.");
            refreshSavedOrders();
            return;
          }
          els.customer.value = b.customerId;
          renderSummary();
          fillLines(b.lines);
          // A cancelled or dispatched order fills the screen but starts no amendment: Save
          // order then saves its lines as a new order.
          if (b.cancelled === true) {
            cancelAmendment();
            showSaved(cancelledMessage(b.orderId, true));
          } else if (typeof b.dispatchDate === "string") {
            cancelAmendment();
            showSaved(dispatchedMessage(b.orderId, true));
          } else {
            loadOrderForAmendment(b.orderId, b.lines);
          }
          refreshSavedOrders();
        } else if (res.status === 404) {
          showSaved(notFoundMessage(text));
          refreshSavedOrders();
        } else {
          showError(errorText(res.status, b && b.error));
        }
      }, function () {
        blockPage(false);
        showError(notReachable(used));
      });
  }

  // Check with a saved order loaded: asks what the amendment would decide, saving nothing.
  // The order stays loaded, so Save amendment still follows.
  function runPreview() {
    var used = backend;
    var orderId = loadedOrderId;
    if (busy || els.check.disabled || orderId === 0) return;
    clearResult();
    blockPage(true);

    fetch(BACKENDS[used].base + "/api/orders/" + orderId + "/amendment-checks", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(orderPayload(""))
    })
      .then(function (r) {
        return r.json().catch(function () { return null; }).then(function (body) {
          return { status: r.status, body: body };
        });
      })
      .then(function (res) {
        blockPage(false);
        var b = res.body;
        var gone = orderGoneMessage(orderId, res.status, b && b.error);
        if (res.status === 200 && b && b.saved === false && b.result) {
          // A preview never saves; any other answer is a backend error, not "nothing was saved".
          showResult(b.result, used);
          showSaved(previewMessage(orderId));
        } else if (gone) {
          showSaved(gone);
          cancelAmendment();
        } else {
          showError(errorText(res.status, b && b.error));
        }
      }, function () {
        blockPage(false);
        showError(notReachable(used));
      });
  }

  function runCheck() {
    if (loadedOrderId > 0) { runPreview(); return; }
    var token = loadToken;
    var used = backend;
    var customerId = els.customer.value;
    var asOfDate = els.asOf.value;
    var sentChange;
    if (busy || !customerId) return;
    clearResult();
    sentChange = changeToken;
    holdBusy(true);
    updateButtons();

    var payload = { customerId: customerId, asOfDate: asOfDate };
    if (lines.length > 0) {
      payload.lines = lines.map(function (l) { return { productId: l.productId, quantity: l.quantity }; });
      if (els.partial.checked) payload.allowPartial = true;
      if (originalLines) payload.originalLines = originalLines;
    } else {
      payload.orderTotal = els.total.value;
    }

    fetch(BACKENDS[used].base + "/api/credit-checks", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload)
    })
      .then(function (r) {
        return r.json().catch(function () { return null; }).then(function (body) {
          return { status: r.status, body: body };
        });
      })
      .then(function (res) {
        holdBusy(false);
        updateButtons();
        if (token !== loadToken || sentChange !== changeToken) return;
        var err = res.body && res.body.error;
        if (res.status === 200 && res.body && res.body.decision) {
          showResult(res.body, used);
        } else {
          showError(errorText(res.status, err));
        }
      }, function () {
        holdBusy(false);
        updateButtons();
        if (token !== loadToken || sentChange !== changeToken) return;
        showError(notReachable(used));
      });
  }

  Array.prototype.forEach.call(els.buttons, function (btn) {
    btn.addEventListener("click", function () {
      if (btn.dataset.backend === backend) return;
      if (loadedOrderId > 0) cancelAmendment(); // order numbers belong to one backend
      backend = btn.dataset.backend;
      saveBackend(backend);
      renderSwitch();
      loadCustomers();
    });
  });

  els.product.addEventListener("change", renderBreaks);
  els.add.addEventListener("click", function () {
    var p = selectedProduct();
    if (!p) return;
    if (lines.length >= 100) { showError("An order can have at most 100 lines."); return; }
    lines.push({ productId: p.id, name: p.name, quantity: els.qty.value });
    els.qty.value = "";
    clearResult();
    renderLines();
    els.qty.focus();
  });
  els.qty.addEventListener("keydown", function (e) {
    if (e.key === "Enter") { e.preventDefault(); els.add.click(); }
  });

  els.amend.addEventListener("click", toggleAmendment);
  els.save.addEventListener("click", runSave);
  els.loadOrder.addEventListener("click", runLoad);
  els.cancelOrder.addEventListener("click", runCancel);
  els.dispatchOrder.addEventListener("click", runDispatch);
  els.orderNumber.addEventListener("keydown", function (e) {
    if (e.key === "Enter") { e.preventDefault(); runLoad(); }
  });
  els.customer.addEventListener("change", function () {
    cancelAmendment(); renderSummary(); clearResult(); refreshSavedOrders();
  });
  // On the closed drop-down the arrow, Home, End and Page keys open the list instead of moving
  // the selection, because a move would be a pick and would load the order. A typed character
  // (type-ahead) would also move it, so it is swallowed without opening the list; Space is left
  // alone because it opens the list rather than changing the value. Alt+Down and F4 are left
  // alone. Only a click or Enter in the open list (or a script) fires "change".
  els.savedOrders.addEventListener("keydown", function (e) {
    if (e.altKey) return;
    if (e.key.length === 1 && e.key !== " " && !e.ctrlKey && !e.metaKey) { e.preventDefault(); return; }
    if (["ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown"].indexOf(e.key) === -1) return;
    e.preventDefault();
    try {
      if (typeof els.savedOrders.showPicker === "function") els.savedOrders.showPicker();
    } catch (err) { /* the picker cannot open here; the key still does not move the selection */ }
  });
  // Picking a saved order puts its number in the box and loads it as Load order does; the
  // drop-down goes back to its prompt.
  els.savedOrders.addEventListener("change", function () {
    var picked = els.savedOrders.value;
    els.savedOrders.selectedIndex = 0;
    if (picked === "" || busy) return;
    els.orderNumber.value = picked;
    runLoad();
  });
  els.partial.addEventListener("change", clearResult);
  els.asOf.addEventListener("input", clearResult);
  els.asOf.addEventListener("change", clearResult);
  els.form.addEventListener("submit", function (e) { e.preventDefault(); runCheck(); });

  els.asOf.value = localDateString();
  renderSwitch();
  renderLines();
  loadCustomers();
})();
