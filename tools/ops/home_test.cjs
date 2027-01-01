const assert = require("node:assert/strict");
const path = require("node:path");
const { chromium } = require("playwright");
const root = path.resolve(process.env.OPS_SITE_DIR);
const host = "https://museterm.app";
const key = "museterm.home.v1";
const live = process.argv.includes("--live");

async function sample(browser, group) {
  const page = await browser.newPage();
  const outside = [];
  await page.clock.setFixedTime(new Date("2027-01-02T00:00:00Z"));
  await page.addInitScript(value => { Math.random = () => value; }, group === "A" ? 0.49 : 0.5);
  await page.route("**/*", route => {
    const url = new URL(route.request().url());
    if (url.origin === host) {
      if (live) return route.continue();
      return route.fulfill({path:path.join(root,url.pathname.slice(1)||"index.html")});
    }
    outside.push(url.hostname);
    // Do not send test visits or click events to either production collector.
    return route.fulfill({contentType:"text/javascript",body:"",headers:{"access-control-allow-origin":host}});
  });
  const saved = () => page.evaluate(k => localStorage.getItem(k),key);
  const button = name => page.getByRole("button",{name,exact:true});
  const events = () => page.evaluate(() => (window.dataLayer || [])
    .filter(([type]) => type === "event").map(([,name,p]) => [name,p.mt_home_variant,p.exp_variant_string]));
  await page.goto(host);
  assert.equal(await saved(), null);
  assert.deepEqual(outside, []);
  assert.deepEqual(await events(), []);
  for (const width of [320,390,768,1440]) {
    await page.setViewportSize({width,height:860});
    const text = (await page.innerText("h1")).replace(/\s+/g," ").trim();
    assert.equal(text, group === "A" ? "A Mac terminal for AI agents and SSH." : "Chat with your terminal tabs.");
    assert.equal(await page.locator(".heroShot").isVisible(), group === "A");
    assert.equal(await page.locator(".hero .actions a:visible").count(), 2);
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  }
  await button("Allow").click();
  const impression = ["experience_impression","home1_"+group,"MuseTerm-home1-"+group];
  assert.deepEqual(await events(), [impression]);
  assert.equal(await saved(),group);
  await page.addInitScript(value => { Math.random = () => value; },group === "A" ? 0.9 : 0.1);
  await page.reload();
  assert.equal(await page.locator("html").getAttribute("data-home-variant"), group);
  await page.evaluate(() => {
    const link = document.querySelector("a[href$='.dmg']");
    link.addEventListener("click",e=>e.preventDefault(),{once:true});
    link.click();
  });
  const sent = await events();
  assert.deepEqual(sent[0],impression);
  assert.deepEqual(sent[1].slice(0,2),["museterm_download_click","home1_"+group]);
  assert.equal(sent.length,2);
  await page.goto(host+"/help-start.html");
  assert.deepEqual(await events(),[]);
  if (group === "A") {
    await button("Cookie settings").click();
    await button("Decline").click();
    await page.waitForFunction(k=>!localStorage.getItem(k),key);
    await page.goto(host);
    assert.deepEqual(await events(),[]);
  } else {
    await page.clock.setFixedTime(new Date("2027-01-29T06:00:01Z"));
    await page.goto(host);
    assert.equal(await page.locator("html").getAttribute("data-home-variant"),null);
    assert.ok(await page.locator(".hero .homeB").first().isVisible());
    assert.deepEqual(await events(),[]);
  }
  assert.equal(await saved(),null);
  await page.close();
}
(async()=>{
  const browser=await chromium.launch({channel:"chrome"});
  try {
    for (const group of ["A","B"]) await sample(browser,group);
    console.log("PASS homepage A/B layouts, consent, retention, attribution, withdrawal and expiry");
  } finally { await browser.close(); }
})().catch(error=>{console.error(error);process.exitCode=1;});
