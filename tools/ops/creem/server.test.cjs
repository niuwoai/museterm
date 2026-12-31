"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {once} = require("node:events");
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const {createServer, version} = require("./server.cjs");

const now = Date.now();
const through = now + 86400000;
const license = "lk_fixture";
const subscription = {
  id:"sub_fixture", mode:"test", product:{id:"prod_one"},
  status:"active", current_period_end_date:new Date(through).toISOString()
};
const checkout = {
  mode:"test", subscription, status:"completed", customer:{email:"qa@example.invalid"},
  license_keys:[{id:license, key:"do-not-save", product_id:"prod_one"}]
};

async function setup(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "creem-test-"));
  const file = path.join(dir, "billing.json");
  const secret = crypto.randomBytes(32).toString("hex");
  const catalog = {mode:"test", store:"sto_test", products:[{id:"prod_one"}, {id:"prod_two"}]};
  const server = createServer({file, catalog, secret});
  t.after(() => {
    server.close();
    fs.rmSync(dir, {recursive:true, force:true});
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  async function post(endpoint, input, sign = true) {
    const body = JSON.stringify(input);
    const headers = {"Content-Type":"application/json"};
    if (sign) headers["creem-signature"] = crypto.createHmac("sha256", secret).update(body).digest("hex");
    const res = await fetch("http://127.0.0.1:" + server.address().port + "/v1/" + endpoint,
      {method:"POST", headers, body});
    assert.equal(res.headers.get("x-app-version"), version);
    return res;
  }
  const event = (eventType, object, time, sign) =>
    post("webhooks/creem", {eventType, object, created_at:now + time}, sign);
  const get = async () => (await post("entitlements", {license}, false)).json();
  return {event, get, file, post, server, catalog, secret};
}

test("health probe is versioned and contains no billing data", async t => {
  const {server} = await setup(t);
  const res = await fetch("http://127.0.0.1:" + server.address().port + "/healthz");
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("x-app-version"), version);
  assert.deepEqual(await res.json(), {ok:true});
});

test("refund survives restart, replay and an active subscription update", async t => {
  const {event,server,file,catalog,secret} = await setup(t);
  await event("subscription.paid",subscription,0);
  await event("checkout.completed",checkout,1);
  await event("refund.created",{subscription,transaction:{amount_paid:1500,refunded_amount:1500}},2);
  await event("subscription.update",subscription,3);
  await event("checkout.completed",checkout,1);
  assert.equal(fs.statSync(file).mode & 0o077,0);
  server.close();
  assert.throws(() => createServer({secret,file,catalog:{...catalog,mode:"prod"}}), /separate state/);
  const restarted = createServer({secret,file,catalog});
  t.after(() => restarted.close());
  restarted.listen(0,"127.0.0.1");
  await once(restarted,"listening");
  const res = await fetch("http://127.0.0.1:" + restarted.address().port + "/v1/entitlements",
    {method:"POST",body:JSON.stringify({license})});
  assert.deepEqual(await res.json(),{active:false});
});

test("reject unsigned and wrong-mode events, never expose unknown keys", async t => {
  const {event, file, post} = await setup(t);
  assert.equal((await event("checkout.completed", checkout, 0, false)).status, 401);
  assert.equal((await event("checkout.completed", {...checkout, mode:"prod"}, 0)).status, 400);
  assert.equal((await post("entitlements", {license})).status, 404);
  assert.equal(fs.existsSync(file), false);
});

test("late checkout binds keys but cannot undo cancellation or replay", async t => {
  const {event, get, file} = await setup(t);
  await event("subscription.canceled", {...subscription, status:"canceled"}, 3);
  await event("checkout.completed", checkout, 1);
  await event("subscription.active", subscription, 2);
  await event("checkout.completed", checkout, 1);
  assert.deepEqual(await get(), {active:false});
  assert.doesNotMatch(fs.readFileSync(file, "utf8"), /do-not-save|example.invalid/);
});

test("billing cutoff, renewal, upgrade and scheduled cancellation", async t => {
  const {event,get} = await setup(t);
  await event("checkout.completed", checkout, 0);
  assert.deepEqual(await get(), {active:true, product:"prod_one", until:through});
  await event("subscription.scheduled_cancel", {...subscription, status:"scheduled_cancel"}, 1);
  assert.equal((await get()).active, true);
  await event("subscription.update", {...subscription, current_period_end_date:new Date(now-1)}, 2);
  assert.equal((await get()).active, false);
  await event("subscription.paid", {...subscription, product:"prod_two"}, 3);
  assert.equal((await get()).product, "prod_two");
  await event("subscription.expired", subscription, 4);
  assert.equal((await get()).active, false);
});

test("partial refund, full refund, payment and dispute", async t => {
  const {event,get} = await setup(t);
  await event("checkout.completed", checkout, 0);
  await event("refund.created", {subscription, transaction:{amount_paid:2000, refunded_amount:400}}, 1);
  assert.equal((await get()).active, true);
  await event("refund.created", {subscription, transaction:{amount_paid:2000, refunded_amount:2000}}, 2);
  await event("subscription.update", subscription, 3);
  assert.equal((await get()).active, false);
  await event("subscription.paid", subscription, 4);
  assert.equal((await get()).active, true);
  await event("dispute.created", {subscription}, 5);
  assert.equal((await get()).active, false);
});
