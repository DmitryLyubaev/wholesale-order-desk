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

  if (typeof document === "undefined") {
    // Loaded by Node for an ad hoc check of the pure function.
    module.exports = { formatMoney: formatMoney };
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

  function loadCustomers() {
    var token = ++loadToken;
    var used = backend;
    var previous = els.customer.value;
    clearResult();
    customers = [];
    els.customer.textContent = "";
    els.summary.textContent = "";

    fetch(BACKENDS[used].base + "/api/customers")
      .then(function (r) {
        if (!r.ok) throw new Error("HTTP " + r.status);
        return r.json();
      })
      .then(function (list) {
        if (token !== loadToken) return;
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
      })
      .catch(function () {
        if (token !== loadToken) return;
        showError(notReachable(used));
      });
  }

  function runCheck() {
    var token = loadToken;
    var used = backend;
    clearResult();
    els.check.disabled = true;

    fetch(BACKENDS[used].base + "/api/credit-checks", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ customerId: els.customer.value, orderTotal: els.total.value })
    })
      .then(function (r) {
        return r.json().then(function (body) { return { status: r.status, body: body }; });
      })
      .then(function (res) {
        if (token !== loadToken) return;
        if (res.status === 200) {
          var d = res.body;
          els.available.textContent = formatMoney(d.availableCreditCents);
          els.decision.textContent = d.decision.toUpperCase();
          els.decision.className = "decision " + (d.decision === "approve" ? "approve" : "hold");
          els.reason.textContent = d.reasonText;
          els.answered.textContent =
            "Answered by " + BACKENDS[used].label + " (" + BACKENDS[used].host + ")";
          els.result.hidden = false;
        } else {
          var msg = res.body && res.body.error && res.body.error.message;
          showError(msg || "Request failed (HTTP " + res.status + ")");
        }
      })
      .catch(function () {
        if (token !== loadToken) return;
        showError(notReachable(used));
      })
      .then(function () { els.check.disabled = false; });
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
  els.form.addEventListener("submit", function (e) { e.preventDefault(); runCheck(); });

  renderSwitch();
  loadCustomers();
})();
