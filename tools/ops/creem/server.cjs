"use strict";

// Run one instance behind HTTPS. Persist only the billing fields required by MuseTerm.
const crypto = require("node:crypto");
const fs = require("node:fs");
const http = require("node:http");
const path = require("node:path");

const version = fs.readFileSync(path.join(__dirname, "../../../museterm/AppVersion.swift"), "utf8")
  .match(/static let value = "([0-9A-Za-z.-]+)"/)[1];
const licenseID = /^lk_[a-zA-Z0-9_-]{1,128}$/;
const subscriptionID = /^sub_[a-zA-Z0-9_-]{1,128}$/;
const identifier = value => typeof value === "string" ? value : value?.id;
const events = new Set(["active", "paid", "update", "scheduled_cancel", "canceled",
  "paused", "unpaid", "expired", "past_due", "trialing"].map(name => "subscription." + name));

function signed(raw, signature, secret) {
  if (!/^[A-Fa-f0-9]{64}$/.test(signature)) return false;
  const digest = crypto.createHmac("sha256", secret).update(raw).digest();
  return crypto.timingSafeEqual(digest, Buffer.from(signature, "hex"));
}

function normalize(event, catalog) {
  const {eventType: type, object: data, created_at: time} = event;
  const checkout = type === "checkout.completed";
  const reversal = type === "refund.created" || type === "dispute.created";
  if (!checkout && !reversal && !events.has(type)) return null;
  if (!data || !Number.isSafeInteger(time) || time <= 0) throw new SyntaxError();
  const sub = checkout || reversal ? data.subscription : data;
  if (!sub && !data.transaction?.subscription) return null; // one-time orders
  const id = identifier(sub) ?? identifier(data.transaction?.subscription);
  const mode = data.mode ?? sub?.mode ?? data.transaction?.mode;
  if (!subscriptionID.test(id) || mode !== catalog.mode) throw new SyntaxError();
  const product = identifier(sub?.product) ?? identifier(data.product);
  const allowed = catalog.products.some(p => p.id === product);
  if (checkout && !allowed) return null;
  const keys = checkout ? (data.license_keys || []) : [];
  if (!Array.isArray(keys) || keys.some(k => !licenseID.test(k.id) || k.product_id !== product)) {
    throw new SyntaxError();
  }
  if (type === "refund.created") {
    const amount = data.transaction?.amount_paid ?? data.transaction?.amount;
    const refunded = data.transaction?.refunded_amount ?? data.refund_amount;
    if (Number.isFinite(refunded) && Number.isFinite(amount) && refunded < amount) return null;
    if (sub?.last_transaction_id && data.transaction?.id &&
        sub.last_transaction_id !== data.transaction.id) return null;
  }
  const until = Date.parse(sub?.current_period_end_date);
  const enabled = allowed && ["active", "scheduled_cancel", "trialing"].includes(sub?.status) &&
    !["subscription.canceled", "subscription.paused", "subscription.unpaid",
      "subscription.past_due", "subscription.expired"].includes(type) && !reversal;
  if (enabled && !Number.isFinite(until)) throw new SyntaxError();
  return {id, keys: keys.map(k => k.id), time, reversal, paid: type === "subscription.paid",
    state: enabled ? {active:true, product, until} : {active:false}};
}

function ledger(file, catalog) {
  let records = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) :
    {store:catalog.store, mode:catalog.mode, keys:{}, subscriptions:{}};
  if (records.store !== catalog.store || records.mode !== catalog.mode) {
    throw Error("Use a separate state file for each store and environment");
  }
  function apply(event) {
    const change = normalize(event, catalog);
    if (!change) return;
    const {id, keys, time, state, reversal, paid} = change;
    const old = records.subscriptions[id];
    // A late checkout may supply the key after an earlier cancellation or renewal was processed.
    const bindings = keys.filter(key => !records.keys[key]);
    if (keys.some(key => records.keys[key] && records.keys[key] !== id)) throw new SyntaxError();
    const newer = !old || time > old.time ||
      (time === old.time && !state.active && (old.state.active || (reversal && !old.blocked)));
    if (!newer && !bindings.length) return;
    const next = structuredClone(records);
    for (const key of bindings) next.keys[key] = id;
    if (newer) {
      const blocked = reversal || (old?.blocked === true && !(paid && state.active));
      next.subscriptions[id] = {time, blocked, state:blocked ? {active:false} : state};
    }
    const tmp = file + "." + crypto.randomUUID();
    fs.writeFileSync(tmp, JSON.stringify(next), {mode:0o600, flag:"wx"});
    fs.renameSync(tmp, file);
    records = next;
  }
  function lookup(license) {
    if (typeof license !== "string" || !licenseID.test(license)) throw new SyntaxError();
    const entry = records.subscriptions[records.keys[license]];
    if (!entry) return null;
    return entry.state.until <= Date.now() ? {active:false} : entry.state;
  }
  return {apply, lookup};
}

function createServer({secret, catalog, file}) {
  if (!secret || !file || !["prod","test"].includes(catalog.mode) || !catalog.store ||
      !Array.isArray(catalog.products) || !catalog.products.length) throw Error("Missing billing configuration");
  const state = ledger(file, catalog);
  return http.createServer({requestTimeout:15000}, async (request, response) => {
    function send(status, data = {}) {
      response.writeHead(status, {"Content-Type":"application/json","Cache-Control":"no-store","X-App-Version":version});
      response.end(JSON.stringify(data));
    }
    if (request.method === "GET" && request.url === "/healthz") return send(200, {ok:true});
    if (request.method !== "POST") return send(405);
    const webhook = request.url === "/v1/webhooks/creem";
    if (!webhook && request.url !== "/v1/entitlements") return send(404);
    try {
      const chunks = [];
      let bytes = 0;
      for await (const chunk of request) {
        bytes += chunk.length;
        if (bytes > (webhook ? 524288 : 1024)) return send(413);
        chunks.push(chunk);
      }
      const raw = Buffer.concat(chunks);
      if (webhook && !signed(raw, request.headers["creem-signature"], secret)) return send(401);
      const input = JSON.parse(raw);
      if (!input || typeof input !== "object") return send(400);
      if (webhook) {
        state.apply(input);
        return send(200, {received:true});
      }
      const access = state.lookup(input.license);
      return access ? send(200, access) : send(404);
    } catch (error) {
      if (error instanceof SyntaxError) return send(400);
      console.error(JSON.stringify({event:"billing_request_failed",code:error.code ?? "internal"}));
      return send(500);
    }
  });
}

module.exports = {createServer, version};
if (require.main === module) {
  const {CREEM_WEBHOOK_SECRET_FILE:keyFile, OPS_CATALOG:source, OPS_STATE_FILE:file, PORT} = process.env;
  const secret = keyFile ? fs.readFileSync(keyFile,"utf8").trim() : process.env.CREEM_WEBHOOK_SECRET;
  if (!source || !file || !path.isAbsolute(file)) throw Error("Set OPS_CATALOG and an absolute OPS_STATE_FILE");
  const catalog = JSON.parse(fs.readFileSync(source, "utf8"));
  if (process.env.OPS_MODE && catalog.mode !== process.env.OPS_MODE) throw Error("Wrong catalog mode");
  fs.accessSync(path.dirname(file), fs.constants.W_OK);
  const host = process.env.OPS_CONTAINER === "1" ? "0.0.0.0" : "127.0.0.1";
  createServer({secret, catalog, file}).listen(Number(PORT ?? 8787), host);
}
