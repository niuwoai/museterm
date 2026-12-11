import assert from "node:assert/strict"
import test from "node:test"
import { proposeAutoRespond, status } from "../dist/index.js"

test("approve harmless agy command", () => {
  const result = proposeAutoRespond({
    kind: "agy",
    approvalKind: "command",
    subject: "ls -la",
    riskLevel: "readonly",
    selectedNumber: 1,
    preferences: {},
  })
  assert.equal(result.decision, "approve")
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
    preferences: { deniedTools: "secret_\nmuseterm/secret_" },
  })
  assert.equal(result.decision, "skip")
  assert.equal(result.reason, "denied_tool_preference")
})

test("status returns a message", () => {
  const message = status()
  assert.equal(message.type, "message")
  assert.match(message.title, /auto-respond/i)
})
