const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const root = path.resolve(process.env.OPS_SITE_DIR);
const origin = "https://museterm.app";
const id = "G-6VZFPFMP3W";
const endpoint = "https://stats.niuwoai.com/api/send";
const website = "56e1b6ef-ac77-488b-a001-116931c55a2a";
const live = process.argv.includes("--live");
const file = name => fs.readFileSync(path.join(root, name), "utf8");
const urls = [...file("sitemap.xml").matchAll(/<loc>([^<]+)<\/loc>/g)].map(match => match[1]);
assert.equal(new Set(urls).size, 37);
assert.equal(urls.length, 37);
assert.ok(urls.includes(origin + "/help-termbot.html"));
assert.ok(file("robots.txt").includes("Sitemap: " + origin + "/sitemap.xml"));
for (const url of urls) {
  const name = url.slice(origin.length + 1) || "index.html";
  assert.ok(file(name).includes('rel="canonical" href="' + url + '"'));
  assert.equal(file(name).includes("analytics.js"), !["demo.html", "help-tools.html", "agents.html", "tools.html"].includes(name) && !name.startsWith("tool-"));
}
assert.ok(file("report.html").includes("noindex"));
assert.ok(!file("report.html").includes("analytics.js"));
assert.ok(!urls.includes(origin + "/report.html"));

async function previousConsent(browser, choice) {
  const page = await browser.newPage();
  const external = [];
  await page.addInitScript(value => localStorage.setItem("museterm.analytics.v1", value), choice);
  await page.route("**/*", route => {
    const url = new URL(route.request().url());
    if (url.origin === origin) return route.fulfill({path:path.join(root, url.pathname.slice(1) || "index.html")});
    external.push(url.hostname);
    return route.abort();
  });
  await page.goto(origin);
  assert.equal(await page.getByRole("button", {name:"Allow"}).isVisible(), choice === "allow");
  assert.deepEqual(external, []);
  await page.close();
}

async function test(browser) {
  const page = await browser.newPage({ viewport: { width: 375, height: 812 } });
  const errors = [];
  const google = [];
  const tracked = [];
  page.on("request", request => {
    if (request.url() === endpoint && request.method() === "POST") {
      tracked.push({body:request.postDataJSON(), referrer:request.headers().referer});
    }
  });
  page.on("pageerror", error => errors.push(error.name));
  page.on("request", request => {
    if (new URL(request.url()).origin !== origin) google.push(request.url());
  });
  if (!live) {
    await page.route("**/*", route => {
      const url = new URL(route.request().url());
      if (url.origin === origin) {
        const name = url.pathname.slice(1) || "index.html";
        assert.match(name, /^[a-z0-9.-]+$/);
        return route.fulfill({ path: path.join(root, name) });
      }
      if (url.href === endpoint) {
        return route.fulfill({json:{}, headers:{"access-control-allow-origin":origin}});
      }
      if (url.hostname === "www.googletagmanager.com") {
        return route.fulfill({ contentType: "text/javascript", body: "document.cookie='_ga=test; Path=/; Secure'" });
      }
      return route.abort();
    });
  }
  const button = name => page.getByRole("button", {name, exact:true});
  const hasGA = async () => (await page.context().cookies(origin)).some(c => c.name === "_ga");
  await page.goto(origin);
  assert.ok(await button("Allow").isVisible());
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await button("Decline").click();
  await page.reload();
  assert.ok(await button("Allow").isHidden());
  assert.equal(google.length, 0);
  assert.equal(await hasGA(), false);
  await button("Cookie settings").click();
  const signal = page.waitForResponse(response => {
    const url = new URL(response.url());
    return live ? url.hostname.endsWith(".google-analytics.com") && url.pathname === "/g/collect" &&
      url.searchParams.get("tid") === id : url.searchParams.get("id") === id;
  }, {timeout: 20000});
  const visit = page.waitForRequest(req => req.url() === endpoint && req.method() === "POST");
  await button("Allow").click();
  await visit;
  const home = {website,hostname:"museterm.app",url:"/",referrer:""};
  assert.deepEqual(tracked,[{body:{type:"event",payload:home},referrer:undefined}]);
  const response = await signal;
  assert.ok(response.ok());
  if (live) {
    const query = new URL(response.url()).searchParams;
    assert.equal(query.get("en"), "page_view");
    assert.equal(query.get("dl"), origin + "/");
    console.log("GA4 page_view HTTP", response.status());
  }
  await page.waitForFunction(() => document.cookie.includes("_ga="));
  assert.equal(await hasGA(), true);
  const count = () => google.filter(s => s.includes("googletagmanager.com/gtag/js")).length;
  assert.equal(count(), 1);
  if (!live) {
    const download = page.waitForRequest(req => req.url() === endpoint);
    await page.evaluate(() => {
      const link = document.querySelector('a[href$=".dmg"]');
      link.addEventListener("click", event => event.preventDefault(), { once: true });
      link.click();
    });
    await download;
    assert.deepEqual(tracked[1].body, {type:"event",payload:{...home,name:"museterm_download_click"}});
    assert.equal(await page.evaluate(() => window.dataLayer.filter(entry => entry[1] === "museterm_download_click").length), 1);
    await page.goto(origin + "/help-start-ja.html?private=123#fragment", {referer:"https://github.com/example/repo?private=123"});
    const referrer = () => page.evaluate(() => window.dataLayer.find(entry => entry[0] === "config")[2].page_referrer);
    assert.equal(await referrer(), "https://github.com/");
    assert.deepEqual(tracked.at(-1).body.payload,{...home,url:"/help-start-ja.html",referrer:"https://github.com/"});
    await page.goto(origin + "/help-start-de.html", {referer:"https://github.com.example.org/other"});
    assert.equal(await referrer(), "");
    assert.equal(tracked.at(-1).body.payload.referrer,"");
  }
  const previousCount = count();
  const before = tracked.length;
  for (const name of ["demo", "report", "help-tools", "agents", "tools", "tool-mcp", "tool-regex"]) {
    await page.goto(origin + "/" + name + ".html");
    assert.equal(count(), previousCount);
    assert.equal(tracked.length,before);
  }
  await page.goto(origin + "/privacy.html");
  assert.equal(count(), previousCount + 1);
  await button("Cookie settings").click();
  await Promise.all([page.waitForEvent("load"), button("Decline").click()]);
  assert.equal(count(), previousCount + 1);
  assert.equal(await hasGA(), false);
  assert.equal(tracked.length,before + 1);
  assert.deepEqual(errors, []);
  console.log("PASS: sitemap, opt-in, denial, exclusions, persistence, withdrawal");
}

(async () => {
  const browser = await chromium.launch({channel:"chrome"});
  try {
    for (const choice of ["allow","decline"]) await previousConsent(browser,choice);
    await test(browser);
  } finally { await browser.close(); }
})().catch(error => { console.error(error.message.slice(0, 300)); process.exitCode = 1; });
