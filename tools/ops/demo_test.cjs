const assert = require("node:assert/strict");
const { chromium } = require("playwright");
const { pathToFileURL } = require("node:url");
const path = require("node:path");
const { readFile } = require("node:fs/promises");

const demo = pathToFileURL(path.resolve(__dirname, "../../docs/ops/demo/ops.html")).href;
const snapshot = (disk, memory) => ({
  schema: 1, checkedAt: "2026-12-27T00:00:00Z",
  checks: { disk, memory }
});
const measured = percent => ({ state: "measured", percent });

async function load(page, data) {
  await page.locator("#file").setInputFiles({
    name: "test.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(data))
  });
}

async function report(page) {
  const [file] = await Promise.all([
    page.waitForEvent("download"), page.click("#export")
  ]);
  return readFile(await file.path(), "utf8");
}

async function exercise(page, width) {
  await page.setViewportSize({ width, height: 860 });
  await page.goto(demo);
  await page.click("#sample");
  assert.equal(await page.textContent("#summary"), "1 pass · 1 review · 2 incomplete");
  assert.equal(await page.evaluate(() => document.body.scrollWidth <= innerWidth), true);
  if (process.env.OPS_PREVIEW_DIR) {
    await page.screenshot({ path: path.join(process.env.OPS_PREVIEW_DIR, width + ".png"), fullPage: true });
  }
  const sample = await report(page);
  assert.match(sample, /Fictional sample/);
  assert.match(sample, /Timeout \| Skipped \| Incomplete/);
  await load(page, snapshot(measured(90), measured(89)));
  await page.waitForSelector("td.review");
  assert.match(await report(page), /local \| 90% \| 89% \| Review/);
  await load(page, snapshot(measured(95), { state: "unavailable" }));
  await page.waitForSelector("td.incomplete");
  const partial = await report(page);
  assert.match(partial, /95%/);
  assert.doesNotMatch(partial, /Northwind|web-01/);
  await load(page, snapshot(measured(101), measured(20)));
  await page.waitForSelector("#error:not(:empty)");
  assert.equal(await page.isVisible("#export"), false);
  assert.equal(await page.locator("tbody tr").count(), 0);
}

async function run() {
  const browser = await chromium.launch({ channel: "chrome", headless: true });
  try {
    const page = await browser.newPage();
    const faults = [];
    page.on("pageerror", e => faults.push(e.message));
    page.on("request", r => { if (!r.url().startsWith("file:")) faults.push("Unexpected request"); });
    for (const width of [1280, 375, 320]) await exercise(page, width);
    assert.deepEqual(faults, []);
    console.log("PASS: sample, download, partial, invalid, offline and layout at 1280/375/320");
  } finally {
    await browser.close();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
