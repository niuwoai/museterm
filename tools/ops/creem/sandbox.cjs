"use strict";
// Only the test driver can read the merchant test key. The service gets the webhook secret.
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const assert = require("node:assert/strict");
const events = ["checkout.completed", "refund.created", "dispute.created",
  ...["active","trialing","canceled","scheduled_cancel","paid","expired","unpaid","update","past_due","paused"]
    .map(type => "subscription." + type)];

function sandbox(directory) {
  if (!directory || !path.isAbsolute(directory) || (fs.statSync(directory).mode & 0o077)) {
    throw Error("Use a private, absolute OPS_SANDBOX_DIR with permissions 0700");
  }
  const file = name => path.join(directory, name);
  const read = name => JSON.parse(fs.readFileSync(file(name), "utf8"));
  const save = (name, data) => fs.writeFileSync(file(name), JSON.stringify(data), {mode:0o600, flag:"wx"});
  const catalog = read("OpsCatalog.json");
  const {storeId, apiKey} = read("sandbox.json");
  if (catalog.mode !== "test" || storeId !== catalog.store || !apiKey?.startsWith("creem_test_")) {
    throw Error("Expected matching Creem test store and key");
  }
  async function api(route, data, method = data ? "POST" : "GET") {
    const response = await fetch("https://test-api.creem.io/v1/" + route, {
      method, headers:{"x-api-key":apiKey,"Content-Type":"application/json"},
      redirect:"error", signal:AbortSignal.timeout(25000), body:JSON.stringify(data)
    });
    if (!response.ok) throw Error("Creem " + method + " " + route.split(/[/?]/)[0] + " HTTP " + response.status);
    return response.status === 204 ? null : response.json();
  }
  function hookPath() {
    const hook = read("listener.json");
    if (hook.store !== storeId || !/^\w+$/.test(hook.id)) throw Error("Unexpected webhook");
    return "webhooks/" + hook.id;
  }
  async function init() {
    if (fs.existsSync(file("listener.json"))) {
      const current = await api(hookPath());
      assert(current.status === "enabled" && current.delivery_mode === "cli" && current.store_id === storeId);
      return;
    }
    const hook = await api("webhooks", {delivery_mode:"cli",name:"MuseTerm Ops sandbox",events});
    assert(hook.store_id === storeId && hook.delivery_mode === "cli" && hook.secret);
    save("listener.json", {store:storeId,id:hook.id});
    fs.writeFileSync(file("webhook.secret"), hook.secret, {mode:0o600, flag:"wx"});
  }
  async function checkout(plan = "pro", cycle = "month") {
    assert(["pro","agency"].includes(plan) && ["month","year"].includes(cycle));
    const product = catalog.products.find(p => p.plan === plan && p.annual === (cycle === "year"));
    const request = "ops-" + crypto.randomUUID();
    const session = await api("checkouts", {request_id:request, product_id:product.id,
      customer:{email:request+"@example.com"}});
    assert(session.mode === "test" && session.status === "pending");
    const url = new URL(session.checkout_url);
    assert(["https://www.creem.io","https://creem.io"].includes(url.origin) && url.pathname.startsWith("/test/"));
    save(request+".json", {checkout:session.id, product:product.id, url:url.href});
    console.log(request);
  }
  async function sync() {
    const base = hookPath() + "/events/";
    const {items} = await api(base + "pending");
    const results = [];
    for (const event of items) {
      const headers = new Headers(event.headers);
      const status = await local("webhooks/creem", event.body, headers.get("creem-signature"))
        .then(res => res.status, () => 503);
      await api(base + encodeURIComponent(event.id) + "/ack", {status_code:status});
      results.push({event:event.event_type,status});
    }
    console.log(JSON.stringify(results));
    if (results.some(r => r.status !== 200)) throw Error("Webhook delivery failed");
  }
  return {api, checkout, init, sync, read, catalog};
}

function local(route, body, signature) {
  const port = Number(process.env.OPS_PORT || 18787);
  assert(Number.isInteger(port) && port > 0 && port <= 65535);
  const headers = {"Content-Type":"application/json"};
  if (signature) headers["creem-signature"] = signature;
  return fetch("http://127.0.0.1:" + port + "/v1/" + route, {
    method:"POST", body, headers, redirect:"error", signal:AbortSignal.timeout(5000)
  });
}

async function main([command,...args]) {
  const driver = sandbox(process.env.OPS_SANDBOX_DIR);
  if (command === "init") return driver.init();
  if (command === "checkout") return driver.checkout(...args);
  if (command === "sync") return driver.sync();
  throw Error("Expected init, checkout or sync");
}

module.exports = {sandbox,local};
if (require.main === module) main(process.argv.slice(2)).catch(error => {
  console.error(error instanceof SyntaxError ? "Invalid JSON" : error.code || error.message);
  process.exitCode = 1;
});
