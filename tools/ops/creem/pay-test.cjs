"use strict";
// Isolated browser, fictitious customer, Creem's published test cards. No saved browser profile.
const {chromium} = require("playwright");
const assert = require("node:assert/strict");
const {sandbox} = require("./sandbox.cjs");

async function pay(page, order, request, decline) {
  const url = new URL(order.url);
  assert(["https://www.creem.io","https://creem.io"].includes(url.origin));
  assert(url.pathname === "/test/checkout/" + order.product + "/" + order.checkout);
  await page.goto(url.href, {waitUntil:"domcontentloaded"});
  const banner = page.getByText(/This is a test checkout/);
  await banner.waitFor();
  const email = page.getByPlaceholder("johndoe@example.com");
  await email.waitFor();
  assert(await email.inputValue() === request + "@example.com");
  await page.getByPlaceholder("John Doe",{exact:true}).fill("MuseTerm QA");
  await page.getByText("Continue to payment",{exact:true}).click();
  await page.getByText(/Pay with a test card/).filter({visible:true}).first().waitFor();
  const number = decline ? "4507990000000028" : "4111111111111111";
  await page.getByText(number,{exact:true}).filter({visible:true}).first().waitFor();
  const card = page.frameLocator('iframe[src*="sdk-web-card"]');
  for (const [name,value] of [["number",number],["expirationDate","1235"],["cvv","123"]]) {
    const field = card.locator('[name="' + name + '"]');
    await field.click();
    await field.pressSequentially(value,{delay:65});
    assert((await field.inputValue()).replace(/\D/g,"") === value);
  }
  const name = page.locator('[name="cardHolderName"]');
  await name.fill("MuseTerm QA");
  await name.press("Tab");
  await page.waitForTimeout(2400);
  assert(["creem.io","www.creem.io"].includes(new URL(page.url()).hostname));
  assert(new URL(page.url()).pathname === url.pathname && await banner.isVisible());
  const failures = page.getByText(/declined|payment failed|could not be processed/i).filter({visible:true});
  const before = await failures.allInnerTexts();
  await page.getByRole("button",{name:/^Pay \$/}).click();
  if (decline) {
    await failures.nth(before.length).waitFor({timeout:45000});
    assert((await failures.allInnerTexts()).some(text => !before.includes(text)));
  }
}

async function run(request, scenario) {
  assert(/^ops-[0-9a-f-]{36}$/.test(request) && ["success","decline"].includes(scenario));
  const {api,read} = sandbox(process.env.OPS_SANDBOX_DIR);
  const order = read(request+".json");
  const lookup = () => api("checkouts?checkout_id="+encodeURIComponent(order.checkout));
  const session = await lookup();
  assert(session.mode === "test" && session.status === "pending" && session.request_id === request);
  assert(session.id === order.checkout && (session.product.id || session.product) === order.product);
  const browser = await chromium.launch({channel:"chrome"});
  try {
    const page = await browser.newPage({locale:"en-US"});
    await pay(page, order, request, scenario === "decline");
    for (let attempt = 0; attempt < 12; attempt++) {
      await page.waitForTimeout(2000);
      const result = await lookup();
      if (scenario === "success" && result.status === "completed" && result.order.status === "paid") return;
      if (scenario === "decline" && result.status === "pending" && result.order.status === "pending" &&
          !result.subscription && !result.license_keys?.length) return;
    }
    throw Error("No confirmed payment outcome");
  } finally {
    await browser.close();
  }
}
run(...process.argv.slice(2)).then(() => console.log("PASS: test checkout",process.argv[3])).catch(error => {
  console.error(error.name, error.stack.split("\n").find(line=>line.includes("pay-test.cjs:"))?.trim());
  process.exitCode = 1;
});
