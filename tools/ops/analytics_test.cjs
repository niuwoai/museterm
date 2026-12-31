const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const root = path.resolve(process.env.OPS_SITE_DIR);
const origin = "https://museterm.app";
const id = "G-6VZFPFMP3W";
const live = process.argv.includes("--live");
const file = name => fs.readFileSync(path.join(root, name), "utf8");
const urls = [...file("sitemap.xml").matchAll(/<loc>([^<]+)<\/loc>/g)].map(match => match[1]);
assert.equal(new Set(urls).size, 26);
assert.equal(urls.length, 26);
assert.ok(file("robots.txt").includes("Sitemap: " + origin + "/sitemap.xml"));
for (const url of urls) {
  const name = url.slice(origin.length + 1) || "index.html";
  assert.ok(file(name).includes('rel="canonical" href="' + url + '"'));
  assert.equal(file(name).includes("analytics.js"), !["demo.html", "help-tools.html"].includes(name));
}
assert.ok(file("report.html").includes("noindex"));
assert.ok(!file("report.html").includes("analytics.js"));
assert.ok(!urls.includes(origin + "/report.html"));

async function test(browser) {
  const page = await browser.newPage({ viewport: { width: 375, height: 812 } });
  const errors = [];
  const google = [];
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
  await button("Allow").click();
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
    await page.evaluate(() => {
      const link = document.querySelector('a[href$=".dmg"]');
      link.addEventListener("click", event => event.preventDefault(), { once: true });
      link.click();
    });
    assert.equal(await page.evaluate(() => window.dataLayer.filter(entry => entry[1] === "museterm_download_click").length), 1);
    await page.goto(origin + "/help-start-ja.html", {referer:"https://github.com/example/repo?private=123"});
    const referrer = () => page.evaluate(() => window.dataLayer.find(entry => entry[0] === "config")[2].page_referrer);
    assert.equal(await referrer(), "https://github.com/");
    await page.goto(origin + "/help-start-de.html", {referer:"https://github.com.example.org/other"});
    assert.equal(await referrer(), "");
  }
  const previousCount = count();
  for (const name of ["demo", "report", "help-tools"]) {
    await page.goto(origin + "/" + name + ".html");
    assert.equal(count(), previousCount);
  }
  await page.goto(origin + "/privacy.html");
  assert.equal(count(), previousCount + 1);
  await button("Cookie settings").click();
  await Promise.all([page.waitForEvent("load"), button("Decline").click()]);
  assert.equal(count(), previousCount + 1);
  assert.equal(await hasGA(), false);
  assert.deepEqual(errors, []);
  console.log("PASS: sitemap, opt-in, denial, exclusions, persistence, withdrawal");
}

(async () => {
  const browser = await chromium.launch({channel:"chrome"});
  try { await test(browser); } finally { await browser.close(); }
})().catch(error => { console.error(error.message.slice(0, 300)); process.exitCode = 1; });
