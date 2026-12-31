"use strict";
const assert = require("node:assert/strict");
const {setTimeout:wait} = require("node:timers/promises");
const {sandbox,local} = require("./sandbox.cjs");
const {version} = require("./server.cjs");

async function paidOrder(driver, request) {
  assert(/^ops-[0-9a-f-]{36}$/.test(request));
  const order = driver.read(request+".json");
  const session = await driver.api("checkouts?checkout_id="+encodeURIComponent(order.checkout));
  assert(session.mode === "test" && session.request_id === request && session.id === order.checkout);
  assert(session.order.status === "paid" && session.status === "completed");
  assert(session.order.mode === "test" && session.order.currency === "USD");
  const product = driver.catalog.products.find(p => p.id === order.product);
  assert(product && (session.product.id || session.product) === product.id);
  const prices = {pro:[1500,14900],agency:[4900,49900]};
  assert(session.order.amount === prices[product.plan][Number(product.annual)]);
  const license = session.license_keys[0];
  assert(license.mode === "test" && license.product_id === product.id && license.key);
  const sub = session.subscription;
  assert(sub.mode === "test" && /^sub_[\w-]+$/.test(sub.id));
  return {license,sub,product,transaction:session.order.transaction};
}

async function entitlement(order,active) {
  const res = await local("entitlements",JSON.stringify({license:order.license.id}));
  assert(res.ok && res.headers.get("x-app-version") === version);
  const state = await res.json();
  assert(state.active === active);
  if (active) {
    assert(state.product === order.product.id && state.until > Date.now());
    assert(state.until === Date.parse(order.sub.current_period_end_date));
  }
}

async function devices(driver,order,client) {
  await entitlement(order,true);
  const {key,id,product_id} = order.license;
  async function call(action,data) {
    const route = "licenses/" + action;
    if (!client) return driver.api(route,{key,...data});
    const r = await fetch("https://test-api.creem.io/v1/client/" + route, {
      method:"POST",headers:{"Content-Type":"application/json"}, body:JSON.stringify({key,...data}),
      redirect:"error", signal:AbortSignal.timeout(20000)
    });
    if (!r.ok) throw Error("Desktop " + action + " HTTP " + r.status);
    const reply = await r.json();
    assert(reply.store_id === driver.catalog.store && reply.product_id === product_id);
    return reply;
  }
  const before = await call("validate");
  assert(before.id === id && before.product_id === product_id && before.mode === "test");
  const device = await call("activate",{instance_name:"MuseTerm Ops QA"});
  const instance_id = device.instance.id;
  try {
    assert(instance_id && device.id === id && device.instance.status === "active");
    const checked = await call("validate",{instance_id});
    assert(checked.status === "active" && checked.instance.id === instance_id);
  } finally {
    const freed = await call("deactivate",{instance_id});
    assert(freed.instance.id === instance_id && freed.instance.status === "deactivated");
  }
  assert((await call("validate")).activation === before.activation);
}

async function transition(driver,order,action) {
  const {sub,transaction} = order;
  await entitlement(order,true);
  assert(sub.status === "active");
  if (action === "refund") {
    assert(typeof transaction === "string" && sub.last_transaction_id === transaction);
    await driver.api("refunds",{transaction_id:transaction});
  } else {
    await driver.api("subscriptions/"+sub.id+"/cancel",{mode:action});
  }
  const scheduled = action === "scheduled";
  for (let attempt = 0; attempt < 10; attempt++) {
    await wait(2000);
    await driver.sync();
    if (action === "refund") {
      const t = await driver.api("transactions?transaction_id="+encodeURIComponent(transaction));
      if (!t.refunded_amount || t.refunded_amount !== t.amount_paid) continue;
    } else {
      const s = await driver.api("subscriptions?subscription_id="+sub.id);
      if (s.status !== (scheduled ? "scheduled_cancel" : "canceled")) continue;
    }
    try {
      await entitlement(order,scheduled);
      return;
    } catch (err) {
      if (err.code !== "ERR_ASSERTION" || attempt === 9) throw err;
    }
  }
  throw Error("Transition not confirmed");
}

async function run(action,request) {
  const driver = sandbox(process.env.OPS_SANDBOX_DIR);
  const order = await paidOrder(driver, request);
  if (action === "merchant" || action === "desktop") await devices(driver,order,action === "desktop");
  else if (["refund","scheduled","immediate"].includes(action)) await transition(driver,order,action);
  else if (["active","revoked"].includes(action)) await entitlement(order,action === "active");
  else throw Error("Invalid scenario");
  console.log("PASS",order.product.plan,order.product.annual ? "annual" : "monthly",action);
}

run(...process.argv.slice(2)).catch(error => {
  const reason = /^(Desktop|Creem) .*HTTP \d+$/.test(error.message) ? error.message : error.code || error.name;
  console.error(reason, error.stack.split("\n").find(l=>l.includes("order-test.cjs:"))?.trim());
  process.exitCode = 1;
});
