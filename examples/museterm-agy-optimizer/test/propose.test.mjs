import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import test from "node:test"
import { hookAttentionReminder, proposeAutoRespond, status } from "../dist/index.js"

test("package.json declares expected manifest fields and preserves the 0.3.0 permissions", () => {
  const pkg = JSON.parse(readFileSync(new URL("../package.json", import.meta.url), "utf8"))
  assert.equal(pkg.name, "@niuwoai/museterm-agy-optimizer")
  assert.equal(pkg.museterm.schemaVersion, 1)
  assert.equal(pkg.museterm.entry, "dist/index.js")
  assert.deepEqual(pkg.museterm.permissions, [
    "palette",
    "agent.auto_respond",
    "agent.key_remap",
  ])
  assert.deepEqual(
    pkg.museterm.keyRemaps.map((remap) => [
      remap.id,
      remap.from,
      remap.to,
      remap.when,
      remap.galleryUploadPreview,
    ]),
    [
      ["agy-image-paste", "option+char:v", "control+char:v", "clipboard_image", true],
      ["agy-command-image-paste", "command+char:v", "control+char:v", "clipboard_image", true],
    ],
  )
  assert.equal(pkg.museterm.attentionHooks, undefined)
  assert.equal(pkg.museterm.engines.museterm, ">=1.279.0-rc1 <1.279.0 || >=1.279.1-rc1")
  assert.equal(pkg.museterm.preferences.find((p) => p.name === "approval-reminder-mode").default, "delay")
})

test("ignore unknown and delete approvals", () => {
  for (const approvalKind of ["delete", "file_delete", "other", undefined]) {
    assert.equal(proposeAutoRespond({
      kind: "agy", approvalKind, subject: "/tmp/demo.txt", selectedNumber: 1, preferences: {},
    }).decision, "skip")
  }
})

test("file approvals ignore shell risk and tool denials in their subject", () => {
  assert.equal(proposeAutoRespond({
    kind: "agy", approvalKind: "file", subject: "/tmp/blocked.txt", riskLevel: "dangerous",
    selectedNumber: 1, preferences: { "denied-tools": "blocked" },
  }).decision, "approve")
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

test("approve agy file edit and file creation prompts", () => {
  const result = proposeAutoRespond({
    kind: "agy",
    approvalKind: "file",
    subject: "/tmp/storyboard_and_qa.md",
    riskLevel: "unknown",
    selectedNumber: 1,
    preferences: { "enable-auto-respond": true },
  })
  assert.equal(result.decision, "approve")

  const disabled = proposeAutoRespond({
    kind: "agy",
    approvalKind: "file",
    subject: "/tmp/new-file.md",
    riskLevel: "unknown",
    selectedNumber: 1,
    preferences: { "enable-auto-respond": false },
  })
  assert.equal(disabled.decision, "skip")
  assert.equal(disabled.reason, "disabled_by_preference")
})

test("status reports optimizer features", () => {
  const message = status({
    preferences: { "enable-auto-respond": true, "enable-image-paste": false, "approval-reminder-mode": "delay" },
  })
  assert.equal(message.type, "message")
  assert.equal(message.title, "AGY Optimizer")
  assert.match(message.body, /Auto-respond: enabled/i)
  assert.match(message.body, /Approval reminders.*delay/i)
  assert.match(message.body, /Image paste: disabled/i)
})

test("attention hook delays notification and pet reminders by default when auto-respond is active", () => {
  const result = hookAttentionReminder({
    hookID: "agy-approval-reminder",
    tabID: "tab-1",
    tabTitle: "agy",
    isAgent: true,
    agentKind: "agy",
    attentionKind: "approval",
    requiresAnswer: true,
    channels: ["notification", "pet"],
    autoRespondEnabled: true,
    preferences: { "enable-auto-respond": true },
  })
  assert.deepEqual(result, {
    decision: "delay",
    delayMs: 3000,
    channels: ["notification", "pet"],
    reason: "awaiting_agy_auto_respond",
  })
})

test("attention hook supports suppress and off modes and allows when auto-respond is inactive", () => {
  const base = {
    hookID: "agy-approval-reminder",
    tabID: "tab-1",
    tabTitle: "agy",
    isAgent: true,
    agentKind: "agy",
    attentionKind: "approval",
    requiresAnswer: true,
    channels: ["notification", "pet"],
    autoRespondEnabled: true,
  }
  assert.equal(
    hookAttentionReminder({ ...base, preferences: { "approval-reminder-mode": "suppress" } }).decision,
    "suppress",
  )
  assert.equal(
    hookAttentionReminder({ ...base, preferences: { "approval-reminder-mode": "off" } }).decision,
    "allow",
  )
  assert.equal(
    hookAttentionReminder({ ...base, autoRespondEnabled: false, preferences: {} }).decision,
    "allow",
  )
})
