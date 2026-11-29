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
  var INVALID_DATE_TEXT = "Enter a valid date (YYYY-MM-DD).";

  // Error text for a non-success response; err is body.error or undefined.
  function errorText(status, err) {
    if (status === 400 && err && err.code === "INVALID_ORDER_TOTAL") return INVALID_TOTAL_TEXT;
    if (status === 400 && err && err.code === "INVALID_AS_OF_DATE") return INVALID_DATE_TEXT;
    if (err && err.message) return err.message;
    return "Request failed (HTTP " + status + ")";
  }

  if (typeof document === "undefined") {
    // Loaded by Node for an ad hoc check of the pure functions.
    module.exports = { formatMoney: formatMoney, localDateString: localDateString, errorText: errorText };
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
  var loadToken = 0;

  var els = {
    customer: document.getElementById("customer"),
    summary: document.getElementById("summary"),
    total: document.getElementById("total"),
    asOf: document.getElementById("asOf"),
    check: document.getElementById("check"),
    form: document.getElementById("form"),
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

  function clearResult() {
    els.result.hidden = true;
    showError("");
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

  function updateCheck() {
    els.check.disabled = busy || customers.length === 0;
  }

  function loadCustomers() {
    var token = ++loadToken;
    var used = backend;
    var previous = els.customer.value;
    clearResult();
    customers = [];
    els.customer.textContent = "";
    els.summary.textContent = "";
    updateCheck();

    fetch(BACKENDS[used].base + "/api/customers")
      .then(function (r) {
        if (token !== loadToken) return null;
        if (!r.ok) { showError("Request failed (HTTP " + r.status + ")"); return null; }
        return r.json().catch(function () {
          showError("Request failed (HTTP " + r.status + ")");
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
        updateCheck();
      }, function () {
        if (token !== loadToken) return;
        showError(notReachable(used));
      });
  }

  function runCheck() {
    var token = loadToken;
    var used = backend;
    var customerId = els.customer.value;
    var asOfDate = els.asOf.value;
    if (busy || !customerId) return;
    clearResult();
    busy = true;
    updateCheck();

    fetch(BACKENDS[used].base + "/api/credit-checks", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ customerId: customerId, orderTotal: els.total.value, asOfDate: asOfDate })
    })
      .then(function (r) {
        return r.json().catch(function () { return null; }).then(function (body) {
          return { status: r.status, body: body };
        });
      })
      .then(function (res) {
        busy = false;
        updateCheck();
        if (token !== loadToken || customerId !== els.customer.value || asOfDate !== els.asOf.value) return;
        var err = res.body && res.body.error;
        if (res.status === 200 && res.body && res.body.decision) {
          var d = res.body;
          els.available.textContent = formatMoney(d.availableCreditCents);
          els.decision.textContent = d.decision.toUpperCase();
          els.decision.className = "decision " + (d.decision === "approve" ? "approve" : "hold");
          els.reason.textContent = d.reasonText;
          els.answered.textContent =
            "Answered by " + BACKENDS[used].label + " (" + BACKENDS[used].host + ")";
          els.result.hidden = false;
        } else {
          showError(errorText(res.status, err));
        }
      }, function () {
        busy = false;
        updateCheck();
        if (token !== loadToken || customerId !== els.customer.value || asOfDate !== els.asOf.value) return;
        showError(notReachable(used));
      });
  }

  Array.prototype.forEach.call(els.buttons, function (btn) {
    btn.addEventListener("click", function () {
      if (btn.dataset.backend === backend) return;
      backend = btn.dataset.backend;
      saveBackend(backend);
      renderSwitch();
      loadCustomers();
    });
  });

  els.customer.addEventListener("change", function () { renderSummary(); clearResult(); });
  els.asOf.addEventListener("input", clearResult);
  els.asOf.addEventListener("change", clearResult);
  els.form.addEventListener("submit", function (e) { e.preventDefault(); runCheck(); });

  els.asOf.value = localDateString();
  renderSwitch();
  loadCustomers();
})();
