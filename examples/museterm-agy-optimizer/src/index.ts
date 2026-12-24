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

interface CommandInput {
  commandID?: string
  preferences?: Record<string, string | number | boolean>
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
  if (input.preferences["enable-auto-respond"] === false) {
    return { decision: "skip", reason: "disabled_by_preference" }
  }
  if (input.approvalKind === "command" && input.riskLevel === "dangerous") {
    return { decision: "skip", reason: "dangerous_command" }
  }
  if (input.approvalKind === "tool") {
    const rawDenied = input.preferences["denied-tools"] ?? input.preferences.deniedTools ?? ""
    const denied = String(rawDenied)
      .split(/[\n,]/)
      .map((line) => line.trim().toLowerCase())
      .filter((line) => line.length > 0 && !line.startsWith("#"))
    const subject = input.subject.toLowerCase()
    if (denied.some((needle) => subject === needle || subject.startsWith(needle) || subject.includes(needle))) {
      return { decision: "skip", reason: "denied_tool_preference" }
    }
  }
  return { decision: "approve", reason: "default_allow" }
}

export function status(input: CommandInput = {}): MessageResult {
  const autoRespondOn = input.preferences?.["enable-auto-respond"] !== false
  const imagePasteOn = input.preferences?.["enable-image-paste"] !== false
  return {
    type: "message",
    title: "AGY Optimizer",
    body: [
      `Auto-respond: ${autoRespondOn ? "enabled" : "disabled"} (host denylist still applies; MuseTerm presses Yes itself).`,
      `Image paste: ${imagePasteOn ? "enabled" : "disabled"} (Option+V and Command+V map to Ctrl+V in agy when the clipboard holds an image).`,
    ].join("\n"),
  }
}
