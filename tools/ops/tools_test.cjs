"use strict";
const assert = require("node:assert/strict");
const { chromium } = require("playwright");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const origin = "https://museterm.app";
const live = process.argv.includes("--live");
const root = process.env.OPS_SITE_DIR;
const tools = require(path.join(root, "tool-engine.js"));
const compose = run => tools["docker-compose"]({run}).text;
const monthly = {period:"Monthly", time:"02:15", monthday:"31"};
assert.match(tools.cron(monthly, new Date("2028-01-31T02:15:00Z")).note, /^Next runs in UTC\n2028-03-31 02:15/);
assert.throws(() => tools.chmod({mode:"640",file:"../file"}));
assert.throws(() => tools.nginx({port:"80",remote:"80"}));
for (const flag of ["--unknown", "-p 0:2", "-e FOO=$BAR", "-e A=x;id", "--name 'unclosed"]) {
  assert.throws(() => compose("docker run " + flag + " nginx:1.27"));
}
if (process.argv.includes("--parsers")) {
  execFileSync("docker", ["compose","-f","-","config","--quiet"], {
    input:compose("docker run -d -p 127.0.0.1:8080:80 -e 'EXAMPLE=two words' -v /tmp:/data:ro --restart unless-stopped nginx:1.27")
  });
  const config = tools["ssh-config"]({alias:"staging",host:"app.example.com",user:"deploy",port:"2299"});
  const out = execFileSync("ssh",["-G","-T","-F","/dev/stdin","staging"],{input:config.text+"\n", encoding:"utf8"});
  assert.match(out, /^port 2299$/m);
}
async function testTool(page, slug) {
  await page.goto(origin + "/tool-" + slug + ".html");
  const copy = page.locator("#copy");
  const read = () => page.locator("#result").innerText();
  await page.waitForSelector("#copy:enabled",{timeout:7000});
  const initial = await read();
  assert.ok(initial.length);
  await copy.click();
  assert.equal(await page.evaluate(() => window.copied), initial);
  if (slug === "chmod") {
    await page.getByLabel("Owner execute").click();
    assert.match(await read(), /chmod 740 /);
  }
  if (slug === "cron") {
    await page.selectOption("#period","Minutes");
    await page.selectOption("#interval","15");
    assert.equal(await read(),"*/15 * * * *");
  }
  if (slug === "mcp") {
    await page.selectOption("#client","MCP JSON");
    assert.ok(await copy.isDisabled());
    await page.fill("#path","/opt/bin/museterm");
    assert.deepEqual(JSON.parse(await read()).mcpServers.museterm,{command:"/opt/bin/museterm",args:["mcp"]});
  }
  if (slug === "regex") {
    assert.match(initial,/503/);
    await page.fill("#pattern","(");
    await page.waitForSelector("#note.invalid");
    assert.ok(await copy.isDisabled());
    await page.fill("#sample","a".repeat(60)+"!");
    await page.fill("#pattern","(a+)+$");
    await page.waitForFunction(() => document.querySelector("#note").textContent.includes("Time limit"),null,{timeout:5000});
  }
  if (slug === "docker-compose") await page.fill("#run","docker run --unknown nginx");
  if (["ssh-config","nginx","ssh-tunnel"].includes(slug)) await page.fill("#host","bad; echo");
  if (!["cron","chmod","mcp"].includes(slug)) assert.ok(await copy.isDisabled(),slug);
  await page.click("#reset");
  await page.waitForSelector("#copy:enabled");
  assert.equal(await read(),initial);
}
async function main() {
  const browser = await chromium.launch({channel:"chrome"});
  try {
    const errors = [];
    const page = await browser.newPage({viewport:{width:390,height:844},serviceWorkers:"block"});
    await page.addInitScript(() => Object.defineProperty(navigator,"clipboard",{value:{
      writeText: async value => {window.copied = value;}
    }}));
    page.on("pageerror", e => errors.push(e.message));
    await page.route("**/*", route => {
      const url = new URL(route.request().url());
      if (url.origin !== origin || url.search || /analytics/.test(url.pathname)) {
        errors.push(url.pathname);
        return route.abort();
      }
      return live ? route.continue() : route.fulfill({path:path.join(root,path.basename(url.pathname))});
    });
    for (const slug of [...Object.keys(tools),"regex"]) await testTool(page,slug);
    assert.deepEqual(errors,[]);
    console.log("PASS 8 tool pages, defaults, copy, validation, reset, regex timeout and network isolation");
  } finally { await browser.close(); }
}
main().catch(error => {console.error(error);process.exitCode=1;});
