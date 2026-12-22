import type { SidecarChatAction, SidecarController, SidecarHostAPI } from "../../npm/museterm-plugin/src/index.ts"

interface StoredTurn {
  role: "user" | "assistant"
  content: string
}

const HISTORY_KEY = "chat_history_v1"
const MAX_HISTORY_TURNS = 20

function extractSuggestedCommands(markdown: string): string[] {
  const commands: string[] = []
  const fenceRegex = /```(?:bash|sh|zsh|shell)?\n([\s\S]*?)```/gi
  let match: RegExpExecArray | null
  while ((match = fenceRegex.exec(markdown)) !== null) {
    const body = match[1].trim()
    const lines = body
      .split("\n")
      .map((line) => line.trim())
      .filter((line) => line.length > 0 && !line.startsWith("#"))
    if (lines.length === 1 && !commands.includes(lines[0])) {
      commands.push(lines[0])
    }
  }
  return commands.slice(0, 3)
}

export async function createChatSidecar(host: SidecarHostAPI): Promise<SidecarController> {
  let history: StoredTurn[] = []
  let cancelled = false

  return {
    async onInit() {
      const saved = await host.storage.get<StoredTurn[]>(HISTORY_KEY)
      if (Array.isArray(saved)) {
        history = saved.slice(-MAX_HISTORY_TURNS)
      }
    },

    async onMessage(input) {
      cancelled = false
      const userText = (input.text || "").trim()
      if (!userText) return

      host.ui.setStatus("Reading terminal context...")
      let contextBlock = ""
      if (input.includeTerminalContext) {
        const ctx = await host.terminal.getContext()
        if (ctx && ctx.tabID) {
          const recent = (ctx.recentCommands || [])
            .map((c) => `$ ${c.command} (exit=${c.exitCode ?? "?"})`)
            .join("\n")
          contextBlock = [
            `Active Tab: ${ctx.title} (${ctx.targetKind}, env=${ctx.environment})`,
            ctx.workingDirectory ? `Directory: ${ctx.workingDirectory}` : "",
            ctx.shell ? `Shell: ${ctx.shell}` : "",
            recent ? `Recent Commands:\n${recent}` : "",
            ctx.screenTail ? `Visible Screen Tail (redacted):\n${ctx.screenTail}` : "",
          ]
            .filter(Boolean)
            .join("\n")
        }
      }

      const messageId = `a-${Date.now()}`
      host.ui.postMessage({
        id: messageId,
        role: "assistant",
        text: "",
        streaming: true,
      })
      host.ui.setStatus(`Streaming (${input.model || "default"})...`)

      const systemPrompt =
        String(host.preferences["system-prompt"] || "").trim() ||
        "You are MuseTerm Sidecar AI, a concise terminal assistant."

      const messages: Array<{ role: "system" | "user" | "assistant"; content: string }> = [
        ...history.slice(-12),
        {
          role: "user",
          content: contextBlock
            ? `${userText}\n\n<terminal_context>\n${contextBlock}\n</terminal_context>`
            : userText,
        },
      ]

      try {
        const result = await host.ai.streamChat(
          {
            systemPrompt,
            messages,
            provider: input.provider,
            model: input.model,
          },
          (delta) => {
            if (!cancelled) {
              host.ui.appendDelta(messageId, delta)
            }
          }
        )

        const actions: SidecarChatAction[] = extractSuggestedCommands(result.text).map(
          (cmd, index) => ({
            id: `fill-${index}`,
            label: `Fill: ${cmd.length > 36 ? cmd.slice(0, 33) + "..." : cmd}`,
            kind: "fill",
            command: cmd,
          })
        )
        host.ui.finishMessage(messageId, actions)
        host.ui.setStatus(null)

        history.push({ role: "user", content: userText })
        history.push({ role: "assistant", content: result.text })
        history = history.slice(-MAX_HISTORY_TURNS)
        await host.storage.set(HISTORY_KEY, history)
      } catch (err) {
        const reason = err instanceof Error ? err.message : String(err)
        host.ui.postMessage({
          id: messageId,
          role: "assistant",
          text: `Error: ${reason}`,
          streaming: false,
        })
        host.ui.setStatus(null)
      }
    },

    onCancel() {
      cancelled = true
      host.ui.setStatus(null)
    },
  }
}

export async function createWebInspectorSidecar(host: SidecarHostAPI): Promise<SidecarController> {
  return {
    async onWebMessage(payload: unknown) {
      const msg = (payload || {}) as { type?: string; command?: string }
      if (msg.type === "refresh") {
        const [ctx, providers] = await Promise.all([
          host.terminal.getContext(),
          host.ai.listProviders(),
        ])
        host.ui.postWebMessage({ type: "snapshot", context: ctx, providers })
      } else if (msg.type === "fill" && typeof msg.command === "string") {
        await host.terminal.fill(msg.command)
        host.ui.postWebMessage({ type: "filled", command: msg.command })
      }
    },
  }
}
