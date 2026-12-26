import Foundation

/// Single source of truth for MuseTerm's complete AI Skill & usage documentation.
/// Shared by:
/// - macOS client UI (Settings > Tools & Help menu preview/copy/export)
/// - Streamable HTTP MCP server (`help` and `skill` tools + `initialize` instructions)
/// - Embedded Ruby CLI & stdio MCP server (`museterm skill`, `museterm help --full`, MCP `help` & `skill`)
nonisolated enum MuseTermSkillGuide {
    enum Mode: String, Equatable, Sendable {
        case full
        case mobileControl = "mobile_control"
        case httpScoped = "http_scoped"
    }

    struct TopicSection: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let summary: String
        let markdown: String
    }

    static let mcpInitializeInstructions = """
    MuseTerm is a macOS native terminal with AI collaboration, leased terminal control, zero-plaintext secret injection, SSH profiles, session tunnels, event-driven waits, visual preview, playbooks, and split-pane project layouts. Call the `skill` tool (or `help` with `format: "skill"`) first to read the complete MuseTerm usage guide and workflows before operating on tabs.
    """

    static let mobileControlInitializeInstructions = """
    Connected to MuseTerm Mobile Control MCP space. Always call `list_tabs` first and pass explicit tab UUIDs or 4-char shortIDs. Call `skill` or `help` for the complete Mobile Control workflow (takeover_tab, send_text with submit=true, wait_tab, release_tab).
    """

    static let topics: [TopicSection] = [
        TopicSection(
            id: "overview",
            title: "Overview & Core Safety Rules",
            summary: "What MuseTerm provides, transports, and non-negotiable safety boundaries.",
            markdown: """
            ## Overview & Core Safety Rules

            MuseTerm is a native macOS terminal built for human + AI collaboration across local shells and SSH sessions.

            **Interfaces**
            - **MCP (stdio)**: `museterm mcp` — full tool suite over JSON-RPC stdio (paired via Keychain in Settings > Tools).
            - **MCP (Streamable HTTP)**: `http://127.0.0.1:<port>/mcp` — scoped bearer tokens with per-token permissions, recording ACLs, and execution context rules.
            - **CLI**: `museterm <command>` — inspect tabs, read screens/history/commands, wait on events, open SSH profiles, manage tunnels/shortcuts/projects/previews, or print this skill via `museterm skill`.
            - **AppleScript**: `tell application "MuseTerm" ...` (opt-in write gate in Settings > Tools).

            **Core Safety Rules**
            1. **Inspect before acting**: Call `list_tabs` and `read_screen` / `read_commands` before taking over or sending input.
            2. **Explicit target IDs**: Pass the exact tab UUID (or 4-character `shortID` from `list_tabs`) on every mutating call.
            3. **Exclusive 120s leases**: Call `takeover_tab` before `send_text`, `send_key`, `send_mouse`, or `secret_run_in_tab`. Always call `release_tab` when finished.
            4. **Human always wins**: If a human unlocks a tab (`release_reason: "human_unlock"`, `human_intervened: true`), stop and coordinate with the user before taking over again.
            5. **Zero-plaintext secrets**: NEVER pass raw API keys, tokens, or passwords in `send_text`, and NEVER ask the user to paste secrets into chat. Use `${SECRET:<name>}` placeholders or `secret_list` / `secret_request` / `secret_run_in_tab`.
            6. **Background-safe**: Tool input never selects a tab or steals window focus from the user.
            """
        ),
        TopicSection(
            id: "tabs",
            title: "Tabs, Inspection & SSH",
            summary: "Listing tabs, reading screens/history/structured commands, creating tabs, and opening SSH profiles.",
            markdown: """
            ## Tabs, Inspection & SSH

            | Tool | Purpose | Key Arguments |
            | --- | --- | --- |
            | `list_tabs` | List all tabs with UUID, 4-char `shortID`, title, directory, shell, `isSelected`, AI lease state (`aiControlled`, `aiLeaseID`, `aiLeaseExpiresAt`, `aiHumanIntervened`), and detected `agent` status. | `metadata?: boolean` |
            | `read_screen` | Read the redacted visible viewport of a tab. | `tab`, `chars?`, `metadata?` |
            | `read_history` | Read scrollback history of a tab (supports on-demand history fetch). | `tab`, `chars?`, `metadata?` |
            | `read_commands` | Read structured command blocks (command, exit code, lifecycle state, duration, output tail). | `tab`, `chars?`, `query?` |
            | `create_tab` | Open a new local shell tab, optionally in an existing directory. | `directory?`, `timeout?`, `metadata?` |
            | `open_ssh_profile` | Open a saved MuseTerm SSH profile in a new tab by display name. | `profile`, `timeout?`, `metadata?` |

            **`read_commands` query filters**
            - Combine filter tokens with plain text, e.g. `risk:dangerous lifecycle:failed rm` or `state:succeeded boundary:shell`.
            """
        ),
        TopicSection(
            id: "control",
            title: "Leased Terminal Control & Input",
            summary: "Taking over tabs, atomic command submission, idempotency keys, lease renewal/resumption, mouse clicks, and cleanup.",
            markdown: """
            ## Leased Terminal Control & Input

            **Standard Lifecycle**
            1. `takeover_tab(tab)` — acquires an exclusive 120-second AI lease tied to the current MCP connection identity. Locks human keyboard input until released or unlocked.
            2. `send_text(tab, text, submit: true, idempotency_key: "...")` — **preferred way to run shell commands** (especially over SSH). Atomically writes `text` + a single CR (`\\r`) in one PTY frame, normalizes trailing newlines, avoids split text/Enter races, and fails fast if SSH/PTY stalls. Re-sending with the same `idempotency_key` returns `deduplicated: true` without duplicate writes.
               - Set `submit: false` only when typing without executing.
               - Multiline scripts/heredocs are sent as one atomic payload (subject to the tab's multiline safety policy).
            3. `send_key(tab, key, idempotency_key?)` — send control or navigation keys: `ctrl-c`, `tab`, `escape`, `up`, `down`, `left`, `right`, or standalone `enter`.
            4. `send_mouse(tab, column, row, button?)` — send a 1-based terminal cell click (`left`|`middle`|`right`) when the TUI program has mouse tracking enabled and Settings > Behavior > Forward mouse reporting is on. Does not move the macOS cursor.
            5. `renew_tab_control(tab)` — extend the 120s lease. For long-running commands, renew every ~60 seconds while monitoring. Reads and waits do NOT renew the lease; never re-send commands just to renew.
            6. `release_tab(tab)` — always call in your cleanup/finally path. Normal MCP EOF, tab close, and terminal exit also release automatically.

            **Handling Lease Expiry vs Human Unlock**
            - **Natural expiry** (`release_reason: "lease_expired"`, `previous_owner_matches: true`, `human_intervened: false`, `can_auto_reacquire: true`): call `resume_tab_control(tab, lease_id?)` to atomically re-acquire without sending any PTY bytes.
            - **Human unlock** (`release_reason: "human_unlock"`, `human_intervened: true`): stop immediately and ask the user before calling `takeover_tab`. Unlock never kills a running shell command.

            **Local AI Input Archives**
            - Every AI input session is logged locally as JSONL (Settings > Tools > Open AI archives). Password-mode input is omitted and secrets are redacted.
            """
        ),
        TopicSection(
            id: "secrets",
            title: "Secrets Vault & Zero-Plaintext Injection",
            summary: "Injecting credentials safely via ${SECRET:<name>} placeholders or secret_list/secret_request/secret_run_in_tab.",
            markdown: """
            ## Secrets Vault & Zero-Plaintext Injection

            MuseTerm enforces a strict secret boundary: plaintext credentials are rejected (`secret_plaintext_rejected`) and redacted across all tool reads. **Never ask the user to paste a secret into chat or run a command manually.**

            **Path 1 (Easiest): `${SECRET:<name>}` Placeholders in `send_text`**
            - Call `secret_list(query?)` first if you need to check exact vault names, or `secret_request(name, purpose)` if the secret is not yet in the vault.
            - Embed `${SECRET:<name>}` directly in `send_text`:
              - Raw: `echo 'API_KEY=${SECRET:openai}' >> ~/.env`
              - Encodings: `${SECRET:<name>:json}`, `${SECRET:<name>:base64}`, `${SECRET:<name>:shell}`
            - MuseTerm prompts the user natively for one-click approval (optional per-tab trust; outbound network utilities like `curl`/`nc`/`ssh` always re-confirm), injects the real secret locally into the PTY, masks the visible terminal display back to `${SECRET:<name>}`, and dynamically redacts future reads.

            **Path 2 (Explicit Slots): `secret_run_in_tab`**
            - Use `secret_list` / `secret_request` / `secret_generate` to obtain an opaque `muse-secret-ref:<uuid>`.
            - Call `secret_run_in_tab(tab, command: "...{{SLOT}}...", bindings: { SLOT: "muse-secret-ref:<uuid>" | { reference, encoding: "raw"|"json_string"|"base64"|"shell_single" } }, submit?: true, purpose?)`.

            **Additional Secret Tools**
            - `secret_generate(name)` — generate a new random secret in MuseTerm's local vault with Touch ID; returns reference only.
            - `secret_use(tab, profileID, parameters?, bindings?)` — run a locally registered operation template with bound secret references.
            - `secret_capture_kubernetes(tab, context, namespace, resourceName, dataKey, destinationName)` — capture one named Kubernetes Secret key from an already logged-in tab into the local vault as a reference.
            """
        ),
        TopicSection(
            id: "wait",
            title: "Event-Driven Waiting & Session Events",
            summary: "Using read_session_events and wait_session instead of tight polling loops.",
            markdown: """
            ## Event-Driven Waiting & Session Events

            Prefer event-driven waiting over sleep/poll loops:
            1. Call `read_session_events()` (with no `after`) to capture the current cursor `{ appEpoch, sequence }`.
            2. Call `wait_session(spec)` (up to 60s per call) with `{ condition, after, tabID?, commandID?, instanceID?, runID?, activity?, revision?, timeoutSeconds? }`:
               - `condition: "commandFinished"` — wait for a shell command block to finish.
               - `condition: "agentState"` — wait for an Agent activity change (`working|idle|blocked|exited|unknown`).
               - `condition: "attention"` — wait for a new attention item (approval/question/completion/failure).
               - `condition: "outputChanged"` — wait for terminal output revision to advance past `revision`.
               - `condition: "events"` — wait for any new session event after `after`.
            3. If `outcome` is `appRestarted` or `appExited`, re-snapshot state (`list_tabs` + `read_session_events`) before waiting again.
            4. Note: `wait_session` does NOT renew an AI lease. If waiting > 60s while holding a lease, renew with `renew_tab_control` between wait calls.
            5. In Mobile Control mode, use `wait_tab(tab, seconds?: 0.5..15, expect_change?: true)` to wait for screen changes to settle.
            """
        ),
        TopicSection(
            id: "agents",
            title: "Agent State & Attention Inbox",
            summary: "Inspecting AI agents running inside tabs, reporting lifecycle status, and managing attention items.",
            markdown: """
            ## Agent State & Attention Inbox

            | Tool | Purpose |
            | --- | --- |
            | `get_agent_state(tab)` | Read current detected/reported Agent state (`kind`, `activity`, `source`, `blockReason`, `lastResult`). Note: `idle` does not automatically imply success. |
            | `bind_agent(tab, kind)` | Bind a status-only reporter (`claude`, `codex`, `willdeep`, `agy`). Returns a private local `bindingFile` path (never grants PTY input permission). |
            | `report_agent_state(bindingFile, activity, blockReason?, result?)` | Report lifecycle updates (`unknown|working|idle|blocked|exited`, `blockReason: approval|question|other`, `result: completed|failed|interrupted|unknown`). Send heartbeats within 120s or status becomes `unknown`. |
            | `list_attention(tab?)` | List unresolved Agent questions/approvals and unread result summaries. Read state and resolved state are separate. |
            | `acknowledge_attention(itemID, version)` | Mark an exact attention item version as read. Never sends terminal input; pending questions stay unresolved until answered. |
            """
        ),
        TopicSection(
            id: "tunnels",
            title: "Session Tunnels (SSH Port Forwarding)",
            summary: "Opening local 127.0.0.1 tunnels through already-logged-in SSH or multi-hop bastion tabs.",
            markdown: """
            ## Session Tunnels (SSH Port Forwarding)

            MuseTerm can tunnel TCP ports through any tab that is already logged into the deepest reachable server (even across jump hosts/bastions). Local listeners always bind strictly to `127.0.0.1`.

            - `list_session_tunnels()` — list active or recently failed tunnels.
            - `list_session_tunnel_presets()` — list recently used tunnel presets (id, name, targetHost, targetPort, localPort).
            - `start_session_tunnel(tab?, preset? | targetHost + targetPort + localPort, name?, timeout?, metadata?)` — start a tunnel in a tab.
            - `stop_session_tunnel(tab?, timeout?, metadata?)` — stop the tunnel occupying a tab.

            **Tip**: A running session tunnel occupies its terminal tab. Use a separate tab for normal shell commands while the tunnel is active.
            """
        ),
        TopicSection(
            id: "shortcuts",
            title: "Recorded Shortcuts",
            summary: "Discovering, creating, and replaying recorded terminal shortcuts safely.",
            markdown: """
            ## Recorded Shortcuts

            - `list_shortcuts(timeout?)` — list recorded shortcuts with IDs, titles, step counts, Touch ID requirements, and whether AI playback is allowed.
            - `save_shortcut(shortcut, steps, replace?, requiresUserAuthentication?, allowsAutomationPlayback?, timeout?)` — create or replace a plain-text shortcut (up to 24 steps; each step has `text`, optional `delayMilliseconds`, optional `sendReturn` default `true`). Cannot store passwords or overwrite shortcuts containing protected echo-off input.
            - `play_shortcut(shortcut, tab?, timeout?, metadata?)` — replay a shortcut in a tab. Refuses shortcuts containing protected echo-off input or marked non-automatable. Shortcuts requiring Touch ID wait for user authentication at the Mac (pass an adequate `timeout`).
            """
        ),
        TopicSection(
            id: "playbooks",
            title: "Automation Playbook Drafts",
            summary: "Submitting multi-step automation playbooks for local human review.",
            markdown: """
            ## Automation Playbook Drafts

            - `submit_playbook_draft(title, steps, summary?, variables?, tags?, targets?)`
              - Queues a draft in MuseTerm's sidebar under **Recordings > Automation Playbooks** for human review. Never auto-saves, overwrites, or executes commands.
              - `variables`: map of `name -> single-line string` referenced as `{{name}}` in step commands. Sensitive variable names/values are rejected.
              - `targets`: optional array of `{ kind: "selected_tab" | "ssh_profile" | "ssh_profile_name", value? }`.
              - `steps`: 1–64 items with `{ command, name?, delayMilliseconds?, continueOnError? }`.
            """
        ),
        TopicSection(
            id: "preview",
            title: "Source-Bound Visual Preview",
            summary: "Rendering Markdown, Mermaid diagrams, and images inside MuseTerm's preview panel.",
            markdown: """
            ## Source-Bound Visual Preview

            - `preview(tab, path? | markdown? | image?, title?, close?, timeout?)`
              - Provide **exact tab UUID** and **exactly one** of:
                - `path`: absolute local path to an image or Markdown file on this Mac.
                - `markdown`: raw Markdown string (up to 2 MiB; supports rich formatting and diagrams).
                - `image`: base64-encoded image bytes (up to 20 MiB decoded; optional `title` label).
                - `close: true`: close the tab's preview panel.
              - Does NOT select the tab, take control, or send terminal input.
              - For SSH tabs, send `markdown` or base64 `image` bytes instead of a remote filesystem path.
            """
        ),
        TopicSection(
            id: "project",
            title: "Projects & Split-Pane Layouts",
            summary: "Organizing projects, tabs, and horizontal/vertical split panes programmatically.",
            markdown: """
            ## Projects & Split-Pane Layouts

            - `project_layout(operation, ...)`
              - Operations: `list`, `createProject`, `renameProject`, `createTab`, `split`, `moveTerminal`, `moveTab`, `reorderProjects`, `reorderTabs`, `resizeSplit`, `focus`, `closeTerminal`, `closeTab`, `closeProject`.
              - Use exact UUIDs (`projectID`, `layoutTabID`, `terminalID`, `splitID`) returned by `project_layout(operation: "list")`.
              - Pass `workspaceID`, `expectedEpoch`, and `expectedRevision` for optimistic concurrency protection.
              - Background mutations preserve user focus unless `focus: true` is passed.
              - Closing a running terminal requires `terminateRunning: true`.
            """
        ),
        TopicSection(
            id: "cli",
            title: "MuseTerm CLI Reference",
            summary: "Complete command-line interface for shell scripts and non-MCP agents.",
            markdown: """
            ## MuseTerm CLI Reference

            Installed at `~/.local/bin/museterm` (via Settings > Tools > Install CLI):

            ```bash
            museterm --version
            museterm help [--full|--skill] [--topic TOPIC] [--json]
            museterm skill [--topic TOPIC] [--json]
            museterm mcp

            # Inspection & tabs
            museterm tabs
            museterm screen [--tab selected|INDEX|ID] [--chars N] [--json]
            museterm history [--tab selected|INDEX|ID] [--chars N] [--json]
            museterm commands [--tab selected|INDEX|ID] [--chars N] [--query QUERY]
            museterm tab [--timeout SECONDS] [--json] [DIRECTORY]
            museterm ssh [--timeout SECONDS] [--json] PROFILE_NAME

            # Input & keys
            museterm input [--tab selected|INDEX|ID] [--timeout SECONDS] [--json] TEXT
            museterm key [--tab selected|INDEX|ID] [--timeout SECONDS] [--json] enter|ctrl-c|tab|escape|up|down|left|right

            # Tunnels, shortcuts & secrets
            museterm tunnels
            museterm tunnel presets
            museterm tunnel start [--tab selected|INDEX|ID] --target-host HOST --target-port PORT --local-port PORT [--name NAME]
            museterm tunnel stop [--tab selected|INDEX|ID]
            museterm shortcuts [--json]
            museterm shortcut [--tab selected|INDEX|ID] SHORTCUT_TITLE
            museterm shortcut save --title TITLE [--replace OLD_TITLE] [--no-return] [--touch-id] [--no-automation] --step TEXT
            museterm secret generate NAME

            # Events, waits, agents, projects, preview & plugins
            museterm attention [read --item UUID --version N] [--tab UUID]
            museterm wait SPEC_JSON
            museterm project OPERATION [REQUEST_JSON]
            museterm preview [--tab UUID] FILE|--stdin|--close
            museterm agent bind --tab UUID --kind claude|codex|willdeep|agy
            museterm agent report --binding PRIVATE_FILE --activity working|idle|blocked|unknown|exited [--block-reason approval|question|other] [--result completed|failed|interrupted|unknown]
            museterm agent status --tab UUID
            museterm agent events [--after CURSOR_JSON] [--limit N]
            museterm plugin screen --plugin PACKAGE [--tab selected|INDEX|ID] [--timeout SECONDS]
            ```

            **MCP Configuration Example**
            ```json
            {"mcpServers":{"museterm":{"command":"~/.local/bin/museterm","args":["mcp"]}}}
            ```
            """
        ),
        TopicSection(
            id: "plugins",
            title: "Plugins & Reminder Hooks",
            summary: "Overview of MuseTerm's sandboxed Bun/Node plugin system, permissions, and attentionHooks.",
            markdown: """
            ## Plugins & Reminder Hooks

            MuseTerm supports local/bundled plugins (`package.json` `museterm` field, `schemaVersion: 1`) executed in a macOS sandbox with explicit user-confirmed permissions:

            - `palette` / `terminal.fill` / `ai.suggest` / `recording.observe`
            - `agent.screen.read` (`screenProviders`) — bounded live-tail screen classifiers (`museterm plugin screen` for debugging).
            - `agent.auto_respond` (`autoRespondProviders`) — propose `approve` / `skip` on Agent approval menus while the host applies denylists and sends keys.
            - `agent.key_remap` (`keyRemaps`) — zero-overhead native key chord remapping (e.g. clipboard image paste `Option+V`/`Command+V` -> `Ctrl+V` in `agy`).
            - `attention.hook` (`attentionHooks`) — intercept, delay (up to 30s), or suppress macOS system notifications (`notification`) and desktop pet reminders (`pet`) declaratively or via a sandboxed JS export. Pending delayed reminders are automatically cancelled if the attention item resolves (e.g., auto-confirmed by AGY Optimizer).
            - `sidecar.panel` / `ui.modal` / `ui.stage` / `ai.chat` / `terminal.read_context` / `playbook.draft` / `storage` / `paste.history` / `app.guide`.
            """
        ),
    ]

    static let mobileControlTopicIDs: [String] = ["overview", "tabs", "control", "wait", "agents"]

    static var validTopicIDs: [String] {
        topics.map(\.id)
    }

    static func normalizedTopic(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleaned.isEmpty, cleaned != "all" else { return nil }
        return cleaned
    }

    static func sections(topic: String? = nil, mode: Mode = .full) -> [TopicSection] {
        let base: [TopicSection]
        switch mode {
        case .mobileControl:
            base = topics.filter { mobileControlTopicIDs.contains($0.id) }
        case .full, .httpScoped:
            base = topics
        }
        guard let normalized = normalizedTopic(topic) else { return base }
        return base.filter { $0.id == normalized }
    }

    static func renderSkillMarkdown(
        topic: String? = nil,
        mode: Mode = .full,
        version: String = AppVersion.value,
        permittedTools: [String]? = nil
    ) -> String {
        let selected = sections(topic: topic, mode: mode)
        let effective = selected.isEmpty ? sections(topic: nil, mode: mode) : selected
        var parts: [String] = []

        if normalizedTopic(topic) == nil {
            parts.append("""
            ---
            name: museterm
            version: \(version)
            description: Complete AI skill and usage guide for MuseTerm (macOS native terminal MCP, CLI, leased tab control, zero-plaintext secrets, SSH, tunnels, waits, shortcuts, playbooks, previews, project layouts, and plugins).
            ---

            # MuseTerm Complete AI Usage Guide (v\(version))
            """)

            if mode == .mobileControl {
                parts.append("""
                > **Active Mode: Mobile Control MCP** — Only explicit tab UUID / 4-char `shortID` operations in the Mobile Control tool subset (`list_tabs`, `read_screen`, `read_history`, `read_commands`, `wait_tab`, `get_agent_state`, `bind_agent`, `takeover_tab`, `renew_tab_control`, `resume_tab_control`, `release_tab`, `send_text`, `send_key`, `help`, `skill`) are enabled in this session.
                """)
            } else if mode == .httpScoped, let permittedTools {
                let list = permittedTools.sorted().joined(separator: ", ")
                parts.append("""
                > **Active Mode: Streamable HTTP MCP (Scoped Token)** — Tools currently permitted for your bearer token: `\(list)`.
                """)
            }

            let topicList = effective.map { "`\($0.id)` (\($0.title))" }.joined(separator: " · ")
            parts.append("**Topics**: \(topicList)")
        }

        for section in effective {
            parts.append(section.markdown)
        }

        return parts.joined(separator: "\n\n") + "\n"
    }

    static func structuredPayload(
        topic: String? = nil,
        mode: Mode = .full,
        version: String = AppVersion.value,
        permittedTools: [String]? = nil
    ) -> [String: Any] {
        let selected = sections(topic: topic, mode: mode)
        let effective = selected.isEmpty ? sections(topic: nil, mode: mode) : selected
        var payload: [String: Any] = [
            "name": "museterm",
            "version": version,
            "mode": mode.rawValue,
            "availableTopics": sections(topic: nil, mode: mode).map(\.id),
            "topic": normalizedTopic(topic) ?? "all",
            "instructions": mode == .mobileControl ? mobileControlInitializeInstructions : mcpInitializeInstructions,
            "guides": effective.map { section in
                [
                    "id": section.id,
                    "title": section.title,
                    "summary": section.summary,
                    "markdown": section.markdown,
                ]
            },
            "skill": renderSkillMarkdown(
                topic: topic,
                mode: mode,
                version: version,
                permittedTools: permittedTools
            ),
        ]
        if let permittedTools {
            payload["permittedTools"] = permittedTools
        }
        return payload
    }

    /// Generates the embedded Ruby data + helper methods consumed by `MuseTermCLIInstaller`
    /// and `TerminalMCPDispatcher` so CLI, stdio MCP, and Mobile Control MCP share the exact
    /// same skill content with zero drift.
    static var rubyEmbeddedScript: String {
        let topicsPayload = topics.map { section in
            [
                "id": section.id,
                "title": section.title,
                "summary": section.summary,
                "markdown": section.markdown,
            ]
        }
        let jsonData = (try? JSONSerialization.data(withJSONObject: topicsPayload, options: [.sortedKeys])) ?? Data("[]".utf8)
        let topicsBase64 = jsonData.base64EncodedString()
        let fullInstructionsBase64 = Data(mcpInitializeInstructions.utf8).base64EncodedString()
        let mobileInstructionsBase64 = Data(mobileControlInitializeInstructions.utf8).base64EncodedString()
        let mobileTopicList = mobileControlTopicIDs.map { "\"\($0)\"" }.joined(separator: ", ")

        return #"""
        MUSETERM_SKILL_TOPICS_B64 = "\#(topicsBase64)"
        MUSETERM_MCP_INSTRUCTIONS_B64 = "\#(fullInstructionsBase64)"
        MUSETERM_MOBILE_INSTRUCTIONS_B64 = "\#(mobileInstructionsBase64)"
        MUSETERM_MOBILE_TOPIC_IDS = [\#(mobileTopicList)].freeze

        def museterm_skill_topics
          @museterm_skill_topics ||= JSON.parse(MUSETERM_SKILL_TOPICS_B64.unpack1("m").force_encoding(Encoding::UTF_8))
        end

        def museterm_mcp_instructions(mobile: false)
          raw = mobile ? MUSETERM_MOBILE_INSTRUCTIONS_B64 : MUSETERM_MCP_INSTRUCTIONS_B64
          raw.unpack1("m").force_encoding(Encoding::UTF_8)
        end

        def museterm_normalize_topic(raw)
          return nil if raw.nil?
          text = raw.to_s.strip.downcase
          return nil if text.empty? || text == "all"
          text
        end

        def museterm_skill_sections(topic: nil, mobile: false)
          base = mobile ? museterm_skill_topics.select { |s| MUSETERM_MOBILE_TOPIC_IDS.include?(s["id"]) } : museterm_skill_topics
          normalized = museterm_normalize_topic(topic)
          return base if normalized.nil?
          matched = base.select { |s| s["id"] == normalized }
          raise "Unknown topic '#{normalized}'. Available topics: #{base.map { |s| s['id'] }.join(', ')}, all." if matched.empty?
          matched
        end

        # Only render built-in topics. A runtime result must still pass through tool_result_text:
        # its redactor would also hide the example placeholder syntax in this static guide.
        def museterm_guide_result(name, args, mobile:)
          fields = name == "skill" ? %w[topic] : %w[topic format]
          raise "Invalid MuseTerm tool arguments." unless args.is_a?(Hash) && (args.keys - fields).empty?
          format = name == "skill" ? "skill" : (args["format"] || "json").to_s.strip.downcase
          raise "Invalid guide format." unless %w[json skill markdown].include?(format)
          raw = args["topic"]
          raise "Invalid guide topic." unless raw.nil? || raw.is_a?(String)
          topic = museterm_normalize_topic(raw)
          if topic
            section = museterm_skill_sections(mobile: mobile).find { |s| s["id"] == topic }
            raise "Unknown guide topic." unless section
            topic = section.fetch("id")
          end
          if format == "json"
            guide = museterm_help_payload({"topic" => topic}, mobile: mobile)
            guide["tools"] = redact_tool_payload(guide.fetch("tools"))
            text = JSON.pretty_generate(guide)
          else
            text = museterm_render_skill_markdown(topic: topic, mobile: mobile)
          end
          {"content" => [{"type" => "text", "text" => text}]}
        end

        def museterm_render_skill_markdown(topic: nil, mobile: false)
          normalized = museterm_normalize_topic(topic)
          selected = museterm_skill_sections(topic: normalized, mobile: mobile)
          parts = []
          if normalized.nil?
            parts << <<~HEADER.chomp
              ---
              name: museterm
              version: #{VERSION}
              description: Complete AI skill and usage guide for MuseTerm (macOS native terminal MCP, CLI, leased tab control, zero-plaintext secrets, SSH, tunnels, waits, shortcuts, playbooks, previews, project layouts, and plugins).
              ---

              # MuseTerm Complete AI Usage Guide (v#{VERSION})
            HEADER
            if mobile
              parts << "> **Active Mode: Mobile Control MCP** — Only explicit tab UUID / 4-char `shortID` operations in the Mobile Control tool subset (`#{(MOBILE_CONTROL_TOOLS + ['wait_tab']).join('`, `')}`) are enabled in this session."
            end
            topic_list = selected.map { |s| "`#{s['id']}` (#{s['title']})" }.join(" · ")
            parts << "**Topics**: #{topic_list}"
          end
          selected.each { |s| parts << s["markdown"] }
          parts.join("\n\n") + "\n"
        end

        def museterm_help_payload(args = {}, mobile: false)
          args ||= {}
          topic = museterm_normalize_topic(args["topic"])
          selected = museterm_skill_sections(topic: topic, mobile: mobile)
          base_topics = museterm_skill_sections(topic: nil, mobile: mobile).map { |s| s["id"] }
          tools_list = if mobile
            tools = mcp_tools.select { |tool| MOBILE_CONTROL_TOOLS.include?(tool.fetch("name")) }.map do |tool|
              mobile_control_tool_schema(tool)
            end
            tools << mobile_wait_tab_tool_schema
            tools
          else
            mcp_tools
          end
          {
            "name" => "museterm",
            "version" => VERSION,
            "mode" => mobile ? "mobile_control" : "full",
            "topic" => topic || "all",
            "availableTopics" => base_topics,
            "instructions" => museterm_mcp_instructions(mobile: mobile),
            "workflow" => [
              "Call list_tabs and read_screen/read_history/read_commands to inspect the target. Use its explicit UUID or 4-char shortID for every subsequent operation.",
              "Call takeover_tab(tab: UUID) before operating. Requires paired tool write access in MuseTerm Settings. Each MCP process has a separate owner identity; another process cannot write or release your lease.",
              "Call send_text, send_key or send_mouse with the same tab UUID. For running shell commands (especially on SSH tabs), prefer send_text(tab: UUID, text: cmd, submit: true, idempotency_key: key): it writes text + one Enter (CR) atomically in a single PTY write, avoids text/Enter split and duplicate retries, and fails fast if the SSH/PTY is stalled or disconnected. Use send_text(submit: false) only for typing without executing, and send_key for control/navigation keys (ctrl-c, tab, escape, arrows). send_mouse clicks a 1-based terminal cell only while the terminal program has mouse tracking enabled and MuseTerm's mouse-reporting preference is on; it does not move the macOS pointer. Input does not select the tab or bring MuseTerm forward.",
              "The lease expires after 120 seconds without successful input or renew_tab_control. For long commands, renew every 60 seconds while monitoring output. Reads do not renew. Never resend commands just to renew.",
              "Call release_tab in your cleanup/finally path. Normal MCP EOF also attempts release. Terminal exit, tab close and lease expiry release automatically.",
              "Human unlock immediately releases the lease (release_reason: human_unlock, human_intervened: true). Natural 120s timeout releases with release_reason: lease_expired and human_intervened: false. When a write or renew fails with release_reason == lease_expired, previous_owner_matches == true, human_intervened == false and can_auto_reacquire == true, you may call resume_tab_control(tab: UUID, lease_id: optional) to atomically re-acquire without sending PTY bytes. If human_intervened is true or resume_tab_control is denied, stop and coordinate with the human before calling takeover_tab.",
              "Read aiControlled, aiLeaseID, aiLeaseExpiresAt, aiRequiresTakeover, aiLastLeaseReleaseReason and aiHumanIntervened from list_tabs. After release or expiry, either resume_tab_control (only for uncontested natural expiry by the same connection) or explicit takeover_tab is required for further tool writes.",
              "Input archives are local JSONL, accessible from Settings > Tools > Open AI archives. Password-mode input is omitted and recognized secrets redacted. Avoid secrets in visible commands. Partial input is buffered until Enter, interrupt or release.",
              "Secrets & credentials workflow (NEVER pass plaintext secrets to send_text, NEVER ask the user to paste secrets into chat or manually run a command because of secret_plaintext_rejected): (1) Easiest path — embed `${SECRET:<name>}` directly in send_text (e.g. `echo 'mem0_key=${SECRET:mem0}' >> ~/.env`, optional `:json`/`:base64`/`:shell` encoding); call secret_list first if you need to check exact secret names, or secret_request(name, purpose) if the secret does not exist yet. MuseTerm prompts the user natively for one-click approval (with optional per-tab trust; outbound commands like curl/nc always re-confirm), injects the real value locally into the PTY, masks the terminal screen display back to `${SECRET:<name>}`, and dynamically redacts future reads. (2) Alternative explicit path — call secret_run_in_tab(tab: UUID, command: '...{{SLOT}}...', bindings: {SLOT: 'muse-secret-ref:<uuid>' or {reference, encoding: 'raw'|'json_string'|'base64'|'shell_single'}}).",
              "Use a separate tab for tool-driven shortcut playback, file transfer or session tunnels. Controlled tabs support send_text, send_key, send_mouse and secret_run_in_tab. Tool writes require paired write access, a lease owned by this MCP connection, and the MuseTerm UI online. Unlock does not interrupt a running shell command."
            ],
            "guides" => selected,
            "skill" => museterm_render_skill_markdown(topic: topic, mobile: mobile),
            "tools" => tools_list
          }
        end
        """#
    }
}
