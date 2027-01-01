const assert = require("node:assert/strict");
const path = require("node:path");
const { chromium } = require("playwright");

const root = path.resolve(process.env.OPS_SITE_DIR);
const origin = "https://museterm.app";
const endpoint = "https://stats.niuwoai.com/api/send";
const query = "utm_source=x&utm_medium=social&utm_campaign=termbot_launch&utm_content=3tabs_12s";
const paid = query.replace("=social", "=paid_social") + "&utm_term=mac_terminal";
const googleAds = "utm_source=google&utm_medium=cpc&utm_campaign=museterm_us_search_termbot&utm_content=mac_terminal";
const saved = "museterm.campaign.v1";
const live = process.argv.includes("--live");
const realTag = process.argv.includes("--gtag");
const allow = page => page.getByRole("button", {name:"Allow", exact:true}).click();
const session = page => page.evaluate(k => sessionStorage.getItem(k), saved);
const config = page => page.evaluate(() => window.dataLayer?.find(([type]) => type === "config")?.[2]);

// Only load the public site and optionally the real Google library. Intercept both
// collectors before transmission, including in the production smoke test.
async function fixture(browser) {
  const page = await browser.newPage({serviceWorkers:"block"});
  const umami = [], google = [], outside = [];
  await page.route("**/*", async route => {
    const request = route.request();
    const url = new URL(request.url());
    if (url.origin === origin) {
      if (live) return route.continue();
      const file = url.pathname.slice(1) || "index.html";
      assert.match(file, /^[a-z0-9.-]+$/);
      return route.fulfill({path:path.join(root, file)});
    }
    outside.push([url.href, request.postData(), request.headers().referer]);
    if (url.href === endpoint) {
      if (request.method() === "POST") umami.push(request.postDataJSON().payload);
      return route.fulfill({json:{}, headers:{"access-control-allow-origin":origin}});
    }
    if (url.hostname === "www.googletagmanager.com" && url.pathname === "/gtag/js") {
      if (realTag) return route.continue();
      return route.fulfill({contentType:"text/javascript",body:""});
    }
    if (url.hostname.endsWith(".google-analytics.com") && url.pathname === "/g/collect") {
      for (const hit of (request.postData() || "").split("\n")) {
        google.push(Object.fromEntries(new URLSearchParams(url.search + "&" + hit)));
      }
      return route.fulfill({status:204,headers:{"access-control-allow-origin":origin}});
    }
    return route.abort();
  });
  return {page,umami,google,outside};
}

async function download(page) {
  const event = page.waitForResponse(res => res.url() === endpoint &&
    res.request().method() === "POST" && res.request().postDataJSON().payload.name === "museterm_download_click");
  await page.evaluate(() => {
    const a = document.querySelector('a[href$=".dmg"]');
    a.addEventListener("click", e => e.preventDefault(), {once:true});
    a.click();
  });
  await event;
}

async function landing(browser, campaign) {
  const {page,umami,google,outside} = await fixture(browser);
  const secret = "private_canary";
  if (live) await page.goto(origin + "/?" + campaign);
  else await page.goto(origin + "/?" + campaign + "&email=" + secret + "&gclid=" + secret + "&utm_id=" + secret + "#" + secret,
    {referer:(campaign === paid ? "https://example.org/" : "https://github.com/owner/") + secret + "?q=" + secret});
  assert.equal(await session(page), null);
  assert.deepEqual(outside, []);
  await allow(page);
  await download(page);
  const expected = "/?" + campaign;
  const referrer = live || campaign === paid ? "" : "https://github.com/";
  assert.deepEqual(umami.map(p => [p.url,p.name,p.referrer]), [
    [expected, undefined, referrer], [expected, "museterm_download_click", referrer]
  ]);
  const ga = await config(page);
  assert.equal(ga.page_location, origin + "/");
  assert.equal(ga.page_referrer, referrer);
  const labels = new URLSearchParams(campaign);
  assert.equal(ga.campaign_source, labels.get("utm_source"));
  assert.equal(ga.campaign_medium, labels.get("utm_medium"));
  assert.equal(ga.campaign_name, labels.get("utm_campaign"));
  assert.equal(ga.campaign_content, labels.get("utm_content"));
  assert.equal(ga.campaign_term, labels.get("utm_term") ?? undefined);
  assert.equal(JSON.stringify([ga,await session(page)]).includes(secret), false);
  if (realTag) {
    const deadline = Date.now() + 15000;
    while (!google.some(h => h.en === "museterm_download_click") && Date.now() < deadline) {
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    for (const name of ["page_view","museterm_download_click"]) {
      assert.equal(google.filter(h => h.en === name).length,1,name);
      const hit = google.find(h => h.en === name);
      assert.equal(hit.dr || "",referrer);
      assert.equal(hit.dl, origin + "/");
      assert.equal(hit.cs, ga.campaign_source);
      assert.equal(hit.cm, ga.campaign_medium);
      assert.equal(hit.cn, ga.campaign_name);
      assert.equal(hit.cc, ga.campaign_content);
      assert.equal(hit.ck, ga.campaign_term);
    }
  }
  assert.equal(JSON.stringify(outside).includes(secret), false, "unapproved URL or referrer leaked");
  assert.equal(JSON.stringify(outside).includes("gclid="), false);
  assert.ok(!(await page.locator('a[href$=".dmg"]').first().getAttribute("href")).includes("?"));
  await page.close();
}

async function navigation(browser) {
  const {page,umami} = await fixture(browser);
  await page.clock.install();
  await page.goto(origin + "/help-termbot.html?" + query);
  await allow(page);
  await page.goto(origin);
  await download(page);
  assert.equal(umami.at(-1).url, "/?" + query);
  await page.goto(origin + "/?" + paid);
  assert.equal((await config(page)).campaign_medium, "paid_social");
  await page.clock.fastForward(31 * 60 * 1000);
  await download(page);
  assert.equal(umami.at(-1).url, "/");
  assert.equal(await session(page), null);
  assert.equal(await page.evaluate(() => window.dataLayer.filter(x => x[0] === "config").at(-1)[2].campaign_source),null);
  await page.goto(origin + "/help.html");
  assert.equal(await session(page), null);
  assert.equal((await config(page)).campaign_source, undefined);
  await page.goto(origin + "/?" + query);
  await page.getByRole("button", {name:"Cookie settings"}).click();
  await Promise.all([page.waitForEvent("load"),page.getByRole("button",{name:"Decline"}).click()]);
  assert.equal(await session(page), null);
  const count = umami.length;
  await page.goto(origin + "/?" + paid);
  assert.equal(umami.length,count);
  assert.equal(await config(page),undefined);
  await page.close();
}

async function rejectUnsafe(browser) {
  const {page,umami} = await fixture(browser);
  await page.goto(origin + "/?" + query);
  await allow(page);
  for (const unsafe of [
    googleAds.replace("mac_terminal", "mac_terminal_1234"), googleAds + "&utm_campaign=museterm",
    query + "&utm_source=x", query + "&utm_term=example%40example.org",
    query + "&utm_term=" + "a".repeat(256), query + "&utm_term=hello%0A",
    query.replace("termbot_launch","customer_1234"), "utm_content=video",
    query.replace("3tabs_12s","%2526token%253Dabc"), query.replace("=social","=")
  ]) {
    await page.goto(origin + "/?" + unsafe);
    assert.equal((await config(page)).campaign_source, undefined);
    assert.equal(await session(page), null);
    await download(page);
    assert.equal(umami.at(-1).url, "/");
  }
  await page.evaluate(([key,query]) => sessionStorage.setItem(key, JSON.stringify({
    expires:Date.now()+10000, query:query + "&token=unapproved"
  })),[saved,query]);
  await page.goto(origin);
  assert.equal(await session(page),null);
  assert.equal((await config(page)).campaign_name,undefined);
  await page.close();
}

async function priorChoice(browser, choice) {
  const {page,outside} = await fixture(browser);
  await page.addInitScript(option => {
    localStorage.setItem("museterm.analytics.v2",option);
    if (option === "allow") localStorage.setItem("museterm.home.v1","A");
  },choice);
  await page.goto(origin + "/?" + query);
  assert.deepEqual(outside,[]);
  assert.equal(await session(page),null);
  assert.equal(await page.getByRole("button",{name:"Allow"}).isVisible(),choice === "allow");
  await page.close();
}

(async () => {
  const browser = await chromium.launch({channel:"chrome"});
  try {
    for (const campaign of [query,paid,googleAds]) await landing(browser,campaign);
    if (!live && !realTag) {
      await navigation(browser);
      await rejectUnsafe(browser);
      for (const choice of ["allow","decline"]) await priorChoice(browser,choice);
    }
    console.log("PASS UTM", {live,realTag});
  } finally { await browser.close(); }
})().catch(error => {console.error(error);process.exitCode=1;});
