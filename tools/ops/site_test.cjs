const assert = require("node:assert/strict");
const { chromium } = require("playwright");
const { pathToFileURL } = require("node:url");
const path = require("node:path");
const fs = require("node:fs");

const packaged = process.env.OPS_SITE_DIR;
const root = packaged ? path.resolve(packaged) : path.join(
  fs.mkdtempSync(path.join(require("node:os").tmpdir(), "museterm-site-")), "public");
if (!packaged) {
  process.once("exit", () => fs.rmSync(path.dirname(root), {recursive:true,force:true}));
  require("node:child_process").execFileSync("ruby", [path.join(__dirname,"build_site.rb"),root]);
}
const output = process.env.OPS_PREVIEW_DIR;
const testCatalog = process.env.OPS_TEST_CATALOG &&
  JSON.parse(fs.readFileSync(process.env.OPS_TEST_CATALOG, "utf8"));
const pageURL = name => pathToFileURL(path.join(root, name + ".html")).href;
const pages = ["index","ops","demo","pricing","report","policies","privacy","terms","refunds",
  "help","help-start","help-termbot","help-checks","help-schedules","help-billing",
  "help-ssh-config","help-port-forwarding","help-claude-code","help-linux-checklist","terminal-handoff",
  "help-compare","help-codex","help-docker","help-nginx","help-tls","help-tools","help-start-ja","help-start-de",
  "tools","agents","tool-ssh-config","tool-ssh-tunnel","tool-nginx","tool-docker-compose","tool-cron","tool-chmod","tool-regex","tool-mcp"];
const external = new Set(["mailto:support@museterm.app", "https://creem.io/portal/login",
  "https://man.openbsd.org/ssh_config.5", "https://man.openbsd.org/ssh_config.5#LocalForward",
  "https://code.claude.com/docs/en/mcp",
  "https://github.com/niuwoai/homebrew-tap", "https://developers.openai.com/codex/mcp/",
  "https://iterm2.com/documentation-preferences-profiles-colors.html", "https://docs.warp.dev/code/ssh-feature-support/",
  "https://www.termius.com/", "https://docs.docker.com/reference/cli/docker/container/ls/",
  "https://nginx.org/en/docs/switches.html", "https://docs.openssl.org/3.0/man1/openssl-x509/",
  "https://policies.google.com/technologies/partner-sites",
  "https://www.creem.io/privacy", "https://img.niuwoai.com/mac-apps/MuseTerm-1.307.0.dmg"]);

async function layout(page, name, width) {
  await page.setViewportSize({ width, height: 900 });
  await page.goto(pageURL(name));
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
    name + " overflow at " + width);
  const footer = await page.locator("footer a").evaluateAll(links => links.map(link => link.getAttribute("href")));
  for (const required of ["help.html","pricing.html","terms.html","privacy.html","refunds.html",
    "mailto:support@museterm.app","https://creem.io/portal/login"]) assert.ok(footer.includes(required));
  assert.equal(await page.locator("h1").count(),1);
  const installation = ["help-start","help-start-ja","help-start-de"].includes(name);
  assert.equal(await page.locator("a[lang]").count(), installation ? 3 : 0, name);
  assert.equal(await page.locator('[lang^="zh"], [hreflang^="zh"]').count(),0);
  if (name === "tools" || name.startsWith("tool-")) {
    assert.equal(await page.locator('.installPrompt a[href="help-start.html"]').count(),1);
  }
  if (name === "help-termbot") {
    assert.match(await page.innerText("article"), /Press Return yourself/);
    assert.equal(await page.locator('article a[href="help-start.html"]').count(),1);
  }
  if (name === "privacy") {
    const article = page.locator("article");
    assert.match(await article.innerText(), /杭州若然科技有限公司/);
    assert.match(await article.innerText(), /stats\.niuwoai\.com/);
    assert.match(await article.innerText(), /Detailed usage statistics are paused/);
    assert.match(await article.innerText(), /We operate both MuseTerm and some\.im/);
    assert.match(await article.innerText(), /process and access these statistics in mainland China/);
    assert.match(await article.locator(".kicker").innerText(), /January 2, 2027/i);
    assert.match(await article.innerText(), /utm_source.*utm_term/);
    assert.match(await article.innerText(), /session storage.*30 minutes/i);
    assert.ok(await article.locator('a[href="mailto:support@museterm.app"]').first().isVisible());
  }
  const targets = await page.locator("a[href],img[src]").evaluateAll(links => links.map(link => link.href || link.src));
  for (const target of targets) {
    if (external.has(target)) continue;
    const url = new URL(target);
    if (name === "pricing" && testCatalog?.mode === "test" &&
        testCatalog.products.some(item => item.checkout === target)) continue;
    assert.equal(url.protocol, "file:");
    assert.ok(fs.existsSync(url), name + " broken link " + url.pathname);
    const demoState = /\/(demo|report)\.html$/.test(url.pathname) && /^#(run|repeat|recover)(-lab)?$/.test(url.hash);
    const fileURL = url.pathname.endsWith("/") ? new URL("index.html", url) : url;
    if (url.hash && !demoState) assert.ok(fs.readFileSync(fileURL,"utf8").includes('id="' + url.hash.slice(1) + '"'), target);
  }
  if (output && [1440, 390].includes(width)) {
    await page.screenshot({ path: path.join(output, name + "-" + width + ".png") });
  }
}

async function calculators(page) {
  await page.goto(pageURL("help-tools"));
  await page.fill("#expiry", "2032-03-01T10:00");
  await page.click("#renewal button");
  assert.match(await page.innerText("#renewal output"), /2032-01-31 10:00 UTC/);
  await page.fill("#lead", "-1");
  await page.click("#renewal button");
  assert.match(await page.innerText("#renewal output"), /Enter a valid/);
  await page.click("#pressure button");
  assert.match(await page.innerText("#pressure output"), /125.0%.*90.0%.*50.0%/);
  await page.fill("#cpus", "0");
  await page.click("#pressure button");
  assert.match(await page.innerText("#pressure output"), /positive whole/);
}

async function walkthrough(page) {
  await page.goto(pageURL("index"));
  assert.equal(await page.textContent(".mast .brand"), "MuseTerm");
  assert.equal(await page.locator("#sample").count(), 0);
  await page.locator(".terminalShot img").scrollIntoViewIfNeeded();
  await page.locator(".terminalShot img").evaluate(img => img.decode());
  assert.match(await page.getAttribute(".terminalShot img", "src"), /-en\.png$/);
  assert.match(await page.getAttribute("video", "src"), /-en\.mp4$/);
  await page.click('[href="#termbot"]');
  await page.click('[data-example="compare"]');
  assert.ok(await page.locator(".botApi").isVisible());
  assert.match(await page.innerText(".botAnswer"), /port 3001/);
  await page.click('[data-example="switch"]');
  assert.ok(await page.locator(".botApi").isVisible());
  assert.match(await page.innerText(".botAnswer"), /Switched to API/);
  assert.equal(await page.locator(".botCurrent").innerText(),"1 · API");
  assert.ok(await page.locator(".botWeb").isHidden());
  await page.click('[data-example="explain"]');
  assert.match(await page.innerText(".botQuestion"), /What went wrong here/);
  await page.click("#watch");
  await page.waitForFunction(() => document.querySelector("video").currentTime > 0, null, {timeout:5000});
  assert.equal(await page.locator("video").evaluate(video => video.duration), 24);
  await page.locator("video").evaluate(video => { video.currentTime = 17; });
  await page.waitForFunction(() => document.getElementById("chapter").textContent.includes("Control returns"));
  await page.click('#products a[href="ops.html"]');
  assert.equal(page.url(), pageURL("ops"));
  if (await page.getAttribute(".mast .brand", "href") === "./") {
    // file:// cannot serve directory indexes. Assert the public URL before loading the local file.
    const href = await page.getAttribute(".mast .brand", "href");
    assert.equal(new URL(href, "https://museterm.app/ops.html").pathname, "/");
    await page.goto(pageURL("index"));
  } else {
    await page.click(".mast .brand");
  }
  assert.equal(page.url(), pageURL("index"));
  await page.click('#navigation a[href="ops.html"]');
  await page.click("#sample");
  assert.match(await page.textContent("#story"), /94%/);
  await page.click("#repeat");
  assert.match(await page.textContent("#story"), /No duplicate/);
  await page.click("#recover");
  assert.match(await page.textContent("#story"), /68%.*web-04/);
  await page.click("#openReport");
  assert.match(await page.textContent("#summary"), /3 pass · 0 review · 1 incomplete/);
  if (output) {
    await page.pdf({ path: path.join(output, "MuseTerm-report.pdf"), format: "A4", printBackground: true });
  }
  await page.click("#back");
  assert.equal(await page.getAttribute("#recover", "aria-pressed"), "true");
  await page.click("#lab");
  assert.equal(await page.locator("tbody tr").count(), 3);
  await page.click("aside a:first-of-type");
  assert.match(await page.textContent("#story"), /92%/);
  await page.click("aside a:nth-of-type(2)");
  assert.match(await page.textContent("#story"), /94%/);
  await page.click("#recover");
  await page.click("aside a:last-of-type");
  assert.equal(await page.textContent("#title"), "Fjord Labs");
  assert.match(await page.textContent("#story"), /61%/);
}

async function plans(page) {
  await page.setViewportSize({width: 375, height: 812});
  await page.click(".menu");
  await page.click('#navigation a[href="pricing.html"]');
  const prices = page.locator(".cost strong");
  async function checkLinks(annual) {
    if (!testCatalog) return;
    assert.equal(testCatalog.mode, "test");
    for (const plan of ["pro", "agency"]) {
      const product = testCatalog.products.find(p => p.plan === plan && p.annual === annual);
      const link = page.locator('.price:has([data-tier="' + plan + '"]) a.btn');
      assert.equal(await link.getAttribute("href"), product.checkout);
      assert.match(await link.innerText(), /Test checkout/);
    }
  }
  await checkLinks(false);
  assert.deepEqual(await prices.allTextContents(), ["$0", "$15", "$49"]);
  await page.click("#annual");
  await checkLinks(true);
  assert.deepEqual(await prices.allTextContents(), ["$0", "$149", "$499"]);
  assert.match(await page.textContent(".featured .terms"), /\$31/);
  assert.match(await page.textContent(".price:last-child .terms"), /\$89/);
  await page.click("#monthly");
  await checkLinks(false);
  assert.deepEqual(await prices.allTextContents(), ["$0", "$15", "$49"]);
}

async function run() {
  const browser = await chromium.launch({channel:"chrome", headless:true});
  try {
    const page = await browser.newPage({offline:true});
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    page.on("request", request => { if (!request.url().startsWith("file:")) errors.push("Unexpected network request"); });
    for (const width of [320, 375, 390, 768, 900, 1280, 1440]) {
      for (const name of pages) await layout(page, name, width);
    }
    await calculators(page);
    await walkthrough(page);
    await plans(page);
    assert.deepEqual(errors, []);
    await page.goto(pageURL("help"));
    await page.click('article a[href="help-billing.html"]');
    await page.click('article a[href="refunds.html"]');
    assert.match(await page.locator("main").innerText(),/14 calendar days/);
    console.log("PASS:", pages.length * 7, "layouts, help, policies, terminal video, product navigation, alerts, recovery, report, clients, mobile navigation, pricing");
  } finally {
    await browser.close();
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
