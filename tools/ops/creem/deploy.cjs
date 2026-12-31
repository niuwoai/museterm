"use strict";
const fs = require("node:fs");
const path = require("node:path");
const {execFileSync} = require("node:child_process");
const assert = require("node:assert/strict");

const mode = process.env.OPS_MODE || "test";
const folder = process.env.OPS_CONFIG_DIR || process.env.OPS_SANDBOX_DIR;
assert(["test","prod"].includes(mode) && folder && path.isAbsolute(folder));
assert(!(fs.statSync(folder).mode & 0o077), "Use a private directory");
const {store,products,mode:environment} = JSON.parse(fs.readFileSync(path.join(folder,"OpsCatalog.json"),"utf8"));
assert(environment === mode && /^sto_[\w-]+$/.test(store));
const ids = products.map(p => p.id);
assert(ids.length === 4 && new Set(ids).size === 4 && ids.every(id => /^prod_[\w-]+$/.test(id)));
const secret = fs.readFileSync(path.join(folder,"webhook.secret"),"utf8").trim();
assert(secret.length >= 16);
const catalog = {mode,store,products:ids.map(id => ({id}))};
const version = require("./server.cjs").version;
const project = "museterm-ops-" + mode;
function compose(args, input) {
  execFileSync("docker", ["compose","-f","compose.yaml","-p",project,...args], {
    cwd:__dirname, env:{...process.env,OPS_MODE:mode,OPS_BUILD:version}, input,
    stdio:["pipe","inherit","inherit"]
  });
}

compose(["build","billing"]);
compose(["run","--rm","-T","--no-deps","configure"],JSON.stringify({catalog,secret}));
compose(["up","--no-build","--force-recreate","-d","--wait","--wait-timeout","60","billing"]);
compose(["ps","billing"]);
