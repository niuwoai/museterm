import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import test from "node:test"
import { checkPluginPackage } from "../../../npm/museterm-plugin/dist/index.js"
import { proposeAutoRespond, status } from "../dist/index.js"

test("package.json passes SDK manifest validation", () => {
  const pkg = JSON.parse(readFileSync(new URL("../package.json", import.meta.url), "utf8"))
  assert.deepEqual(checkPluginPackage(pkg, { appVersion: "1.274.5" }), [])
  assert.deepEqual(
    pkg.museterm.keyRemaps.map((remap) => [remap.id, remap.from, remap.to, remap.when]),
    [
      ["agy-image-paste", "option+char:v", "control+char:v", "clipboard_image"],
      ["agy-command-image-paste", "command+char:v", "control+char:v", "clipboard_image"],
    ],
  )
})

test("approve harmless agy command", () => {
  const result = proposeAutoRespond({
    kind: "agy",
    approvalKind: "command",
    subject: "ls -la",
    riskLevel: "readonly",
    selectedNumber: 1,
    preferences: { "enable-auto-respond": true },
  })
  assert.equal(result.decision, "approve")
})

test("skip when auto-respond preference is disabled", () => {
  const result = proposeAutoRespond({
    kind: "agy",
    approvalKind: "command",
    subject: "ls -la",
    riskLevel: "readonly",
    selectedNumber: 1,
    preferences: { "enable-auto-respond": false },
  })
  assert.equal(result.decision, "skip")
  assert.equal(result.reason, "disabled_by_preference")
})

test("skip dangerous command risk", () => {
  const result = proposeAutoRespond({
    kind: "agy",
    approvalKind: "command",
    subject: "rm -rf /",
    riskLevel: "dangerous",
    selectedNumber: 1,
    preferences: {},
  })
  assert.equal(result.decision, "skip")
  assert.equal(result.reason, "dangerous_command")
})

test("skip denied MCP tools from preferences", () => {
  const result = proposeAutoRespond({
    kind: "agy",
    approvalKind: "tool",
    subject: "museterm/secret_use",
    riskLevel: "unknown",
    selectedNumber: 1,
    preferences: { "denied-tools": "secret_, museterm/secret_" },
  })
  assert.equal(result.decision, "skip")
  assert.equal(result.reason, "denied_tool_preference")
})

test("status reports optimizer features", () => {
  const message = status({
    preferences: { "enable-auto-respond": true, "enable-image-paste": false },
  })
  assert.equal(message.type, "message")
  assert.equal(message.title, "AGY Optimizer")
  assert.match(message.body, /Auto-respond: enabled/i)
  assert.match(message.body, /Image paste: disabled/i)
})
