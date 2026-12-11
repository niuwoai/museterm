interface AutoRespondInput {
  kind: string
  approvalKind: "command" | "tool"
  subject: string
  riskLevel: string
  selectedNumber: number
  preferences: Record<string, string | number | boolean>
}

interface AutoRespondResult {
  decision: "approve" | "skip"
  reason?: string
}

interface MessageResult {
  type: "message"
  title: string
  body: string
}

/**
 * Soft filter on top of MuseTerm's host denylist. Returning approve never sends keys; the host
 * still re-checks the live menu and types the selected Yes number itself.
 */
export function proposeAutoRespond(input: AutoRespondInput): AutoRespondResult {
  if (input.kind !== "agy") {
    return { decision: "skip", reason: "unsupported_kind" }
  }
  if (input.approvalKind === "command" && input.riskLevel === "dangerous") {
    return { decision: "skip", reason: "dangerous_command" }
  }
  if (input.approvalKind === "tool") {
    const denied = String(input.preferences.deniedTools ?? "")
      .split("\n")
      .map((line) => line.trim().toLowerCase())
      .filter((line) => line.length > 0 && !line.startsWith("#"))
    const subject = input.subject.toLowerCase()
    if (denied.some((needle) => subject === needle || subject.startsWith(needle) || subject.includes(needle))) {
      return { decision: "skip", reason: "denied_tool_preference" }
    }
  }
  return { decision: "approve", reason: "default_allow" }
}

export function status(): MessageResult {
  return {
    type: "message",
    title: "AGY auto-respond",
    body: "May propose approving local agy command and MCP tool menus. MuseTerm keeps the denylist and presses Yes itself.",
  }
}
