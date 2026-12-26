interface AutoRespondInput {
  kind: string
  approvalKind: "command" | "tool" | "file"
  subject: string
  riskLevel: string
  selectedNumber: number
  preferences: Record<string, string | number | boolean>
}

interface AutoRespondResult {
  decision: "approve" | "skip"
  reason?: string
}

interface AttentionHookInput {
  hookID: string
  tabID: string
  tabTitle: string
  isAgent: boolean
  agentKind?: string
  attentionKind: string
  requiresAnswer: boolean
  channels: ("notification" | "pet")[]
  autoRespondEnabled: boolean
  preferences: Record<string, string | number | boolean>
}

interface AttentionHookResult {
  decision: "allow" | "delay" | "suppress"
  delayMs?: number
  channels?: ("notification" | "pet")[]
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
  if (!["command", "tool", "file"].includes(input.approvalKind)) {
    return { decision: "skip", reason: "unsupported_approval" }
  }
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

/**
 * Coordinates system notifications and desktop pet reminders with AGY auto-respond so approvals
 * that get auto-confirmed do not trigger stale "needs confirmation" alerts.
 */
export function hookAttentionReminder(input: AttentionHookInput): AttentionHookResult {
  if (!input.isAgent || input.agentKind !== "agy" || input.attentionKind !== "approval") {
    return { decision: "allow", reason: "not_agy_approval" }
  }
  if (!input.autoRespondEnabled || input.preferences["enable-auto-respond"] === false) {
    return { decision: "allow", reason: "auto_respond_inactive" }
  }
  const mode = String(input.preferences["approval-reminder-mode"] ?? "delay")
  if (mode === "off") {
    return { decision: "allow", reason: "reminder_hook_off" }
  }
  if (mode === "suppress") {
    return {
      decision: "suppress",
      channels: input.channels,
      reason: "suppressed_by_agy_auto_respond",
    }
  }
  return {
    decision: "delay",
    delayMs: 3000,
    channels: input.channels,
    reason: "awaiting_agy_auto_respond",
  }
}

export function status(input: CommandInput = {}): MessageResult {
  const autoRespondOn = input.preferences?.["enable-auto-respond"] !== false
  const imagePasteOn = input.preferences?.["enable-image-paste"] !== false
  const reminderMode = String(input.preferences?.["approval-reminder-mode"] ?? "delay")
  return {
    type: "message",
    title: "AGY Optimizer",
    body: [
      `Auto-respond: ${autoRespondOn ? "enabled" : "disabled"} (commands, tools, and file edits/creations; host denylist still applies; MuseTerm presses Yes itself).`,
      `Approval reminders (notification & pet): ${reminderMode} (cancels pending alert if auto-confirmed).`,
      `Image paste: ${imagePasteOn ? "enabled" : "disabled"} (Option+V and Command+V map to Ctrl+V in agy and show a right-side uploading preview until agy attaches the image).`,
    ].join("\n"),
  }
}
