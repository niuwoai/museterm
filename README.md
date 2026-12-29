# MuseTerm

[Official website](https://museterm.app/) · [Install on Mac](https://museterm.app/help-start.html) · [Watch a terminal handoff](https://museterm.app/terminal-handoff.html)

```sh
brew install --cask niuwoai/tap/museterm
```

**English** | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | [Español](README.es.md) | [Français](README.fr.md)

**A macOS terminal built for the AI era — quick-record shortcuts, multi-harness management, double-Control AI command assist, session tunneling, and decoupled runtime upgrades, all in one native app.**

MuseTerm is a lightweight, fast macOS multi-tab terminal built with SwiftUI and powered by SwiftTerm. It is more than just another terminal emulator: when you juggle multiple AI agents, hop across servers, and jump back and forth between repetitive ops tasks and one-off commands, MuseTerm removes the exact points of friction that slow you down.

## Video Overview

[![MuseTerm Video Overview: Your Symbiotic Terminal with AI](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP-poster.jpg)](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP.mp4)

Click the thumbnail above or play directly: **[Watch the 1-minute HD intro video (1080p MP4)](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP.mp4)**

- `00:00` Intro: MuseTerm · Your Symbiotic Terminal with AI
- `00:09` **01 MCP Orchestration**: Hand an authenticated terminal tab over to AI with an input lock and one-click manual takeover
- `00:37` **02 Mobile Continuity**: Pair Android WillDeep with your Mac via QR code to view and control terminals from your phone
- `00:54` **03 Ops Toolkit**: Built-in sidebar `rz/sz` file transfers and session operations
- `01:04` Get MuseTerm

## Killer Features

### 1. Quick-Record Shortcuts + rz/sz File Transfer + Session Tunneling

Three things constantly slow down daily development and operations: retyping repetitive commands, struggling to move files, and reaching services buried deep inside private networks.

- **Recorded Terminal Shortcuts**: Record input directly from your current terminal and replay it with one click while preserving original timing. Supports Touch ID verification, disallowing AI replay, JSON editing, and tag grouping. Sensitive input is encrypted with AES-GCM, and JSON files only store references.
- **rz/sz File Transfer**: Upload and download directly from the sidebar, with automatic remote `lrzsz` dependency checks and live transfer progress. Never break your flow again because `lrzsz` wasn't installed.
- **Session Tunneling**: After manually SSH-hopping through two or three bastion hosts, forward a local `127.0.0.1` port to MySQL, PostgreSQL, Redis, or any TCP service in the deepest internal network with one click. Automatically uploads a static Go helper first, falling back to Python 3. The right-side inspector shows live routes, traffic, and active connections.

![MuseTerm main interface: project sidebar and terminal](docs/media/museterm-overview.png)

### 2. Unified Multi-Harness / Coding Agent Management

When you're running Claude Code, Codex, and WillDeep at the same time, which tab is running what, what state is each agent in, and who is waiting for your input? MuseTerm's sidebar answers all of that at a glance.

- **Live Agent Identity in the Left Sidebar**: Brand icons plus running/waiting/exited status badges, with full names and detection details on hover. Tab rows also display short shell badges (`zsh`/`bash`/`fish`) and environment tags (`DEV`/`STG`/`PROD`).
- **Clear Session Titles at a Glance**: Local tabs show the current directory name, SSH tabs preserve `user@host`, and agent task names appear on hover.
- **Never Miss Pending Alerts**: When an agent needs an answer or approval, sidebar red dots sync with notifications. Viewed prompts stay visible until you explicitly resume work instead of disappearing after a quick glance. Command failures, completed long-running tasks, and process exits are aggregated in the same list. [Session Events & Agent Integration](docs/AGENT_STATE_EVENTS.md)

### 3. Mobile Terminal Control & Cross-Tab Session Continuity

Connect a paired compatible WillDeep Android app to MuseTerm on your Mac over the internet or LAN, viewing each terminal and agent state with a clean "1 tab = 1 session" model.

- **Cross-Tab Viewing & Switching**: Choose which tab to watch and which session to keep chatting with right from your phone—no need to stay glued to your desk.
- **Natural-Language Control**: After enabling **Allow creating terminal tabs** and **Allow controlling terminal tabs** on your Mac device card, your phone can open new local shell tabs through the WillDeep hub and control them with natural language (change directories, launch `agy` / `codex` / `claude` / `willdeep`, and keep the conversation going).
- **Per-Device Permission Isolation**: Terminal input and tab creation are never granted automatically by scanning a QR code; the secret vault, shortcuts, SSH profile launchers, and mouse events stay isolated. Legacy LAN view, send, and create permissions remain independently authorized per device on the Mac.

Locally on your Mac, you can also detach any running tab into a **borderless floating panel** while keeping the process alive—pin it on top, dock it back into the main window, or close it. Watch build output in one corner while chatting with an agent without crowding a single window.

[Mobile Access Guide](docs/MOBILE_LAN_CONTINUATION.md)

### 4. Double-Tap Control: Instant AI Command Assist

Double-tap `Control` inside any terminal to pop up the AI assist bar at the bottom. Describe what you want in plain language, and MuseTerm uses your current directory, SSH target, user, and shell context to suggest up to two ready-to-insert commands.

For example, type "find files larger than 20MB" and get the corresponding `find` command complete with an explanation and risk level. Clicking **Fill current terminal** only writes the text without pressing Enter—execution always stays in your hands. You can switch the shortcut to double-tap `Shift` or disable it in **Settings › Behavior**.

### 5. AI Terminal Control: You Log In, AI Executes

Via MCP, AI agents can read terminal output, take over a specific tab, and run commands—while everything stays **100% visible** inside MuseTerm.

Typical workflow: you SSH into a server, and an AI agent deploys, runs tests, or inspects logs in that exact same tab. Whenever a password prompt or high-risk confirmation comes up, the AI hands control back—or you click **Unlock and take control** at any time. Unlocking only reclaims keyboard input and never kills running commands.

- **Visible input lock during takeover**, preventing human keystrokes and AI input from colliding
- **AI can voluntarily release control**, and you can unlock manually at any time
- **120-second idle auto-release**, with lease renewal for long-running tasks
- **Write access is off by default**, requiring per-client Keychain pairing that can be revoked anytime
- **All operations are logged locally** with `0600` file permissions

See [Sharing a Terminal with AI](#sharing-a-terminal-with-ai) below for setup details.

### 6. Built-in Secret Management: AI Never Sees Plaintext

MuseTerm includes built-in secret management so **models never receive managed secrets in plaintext**.

- **Generate & Store**: Generate or import secrets in **Settings › Automation › Secrets**. Values are stored in an isolated macOS Data Protection Keychain with syncing disabled, accessible only on this device.
- **Reference Isolation**: Secrets are referenced as `muse-secret-ref:<uuid>`. CLI and MCP tools can only obtain references, and no tool can exchange a reference for plaintext. AI only ever receives a handle, never the credential itself.
- **Write Interception**: Standard terminal and MCP write entry points inspect payloads before committing; suspected plaintext credentials are rejected without echoing the original value.
- **Redacted Reads**: Screen snapshots and command outputs are passed through a redaction projection before reaching the AI tool layer, masking common tokens, API keys, URL credentials, and private key blocks.

[Secret Read/Write Boundary](docs/MUSETERM_SECRET_BOUNDARY.md)

### 7. Decoupled UI & Runtime: Zero-Disruption Upgrades That Keep Every Tab Alive

Upgrading an ordinary terminal forces a full app restart—wiping out half-finished builds, long-lived SSH jump chains, and active AI agents. MuseTerm cleanly separates the **frontend UI** from the **background terminal runtime daemon**:

- **Independent Runtime Hosts Sessions**: Terminal PTYs, local shells, SSH connections, and running jobs are all owned by the standalone background `museterm-runtime` process, independent of the UI window lifecycle.
- **Upgrade the UI Without Touching the Core**: Upgrading MuseTerm replaces only the frontend app without force-killing or restarting the active background runtime just to align versions.
- **Relaunch and Reattach Seamlessly**: Quit and reopen the updated app, and every tab, split layout, scrollback context, SSH session, and active agent is right where you left it. Processes only terminate when you explicitly close a tab or split pane.

[Upgrading & Session Persistence Guide](docs/UPGRADING_QTERM_RUNTIME.md)

## Sharing a Terminal with AI

Connect AI tools like Claude Code over MCP to read terminal content, take over a designated tab, and execute commands. Every action is visible in MuseTerm, and you can click **Unlock and take control** at any time to reclaim the keyboard.

![MCP takes over a terminal, runs tests, and yields control back after manual unlock](docs/media/mcp-ai-takeover.gif)

Demo sequence: **Take over target terminal → Run sample Ruby tests → Manual unlock → Resume typing**. This GIF was converted from a real app window recording driven by a script via the built-in MCP tool bridge; no model was invoked and no Claude Code response was simulated. [Watch MP4](docs/media/mcp-ai-takeover.mp4) · [Media Notes](docs/media/README.md)

![AI takeover state and manual unlock button](docs/media/ai-input-lock.png)

While controlled by AI, the target terminal displays an input lock so human keystrokes and AI input never collide. Unlocking only reclaims input control without interrupting running commands, and the AI can also release control on its own.

### Connecting Claude Code

1. Open **Settings → MCP & command line** in MuseTerm and click **Install CLI**.
2. Register the MCP server in your terminal:

   ```bash
   claude mcp add --transport stdio --scope user museterm -- "$HOME/.local/bin/museterm" mcp
   ```

3. Run `/mcp` in Claude Code to verify that `museterm` is connected. `--scope user` makes the server available across all projects for your user account.
4. To allow AI to send terminal input, enable **Allow paired clients to write** on the same MuseTerm settings page, then click **Pair museterm CLI**.

Example prompt you can give Claude Code:

> Using the MuseTerm MCP, first list the tabs and read the demo terminal. Once confirmed, take over that tab, run `pwd` and `git status --short`, read the output, and release control. Do not touch any other tabs.

The standard MCP workflow is `help` → `list_tabs` → `read_screen` → `takeover_tab` → `send_text` / `send_key` → `release_tab`. Takeover and subsequent operations must reference the same explicit tab UUID within the same MCP connection. For long-running tasks, call `renew_tab_control` to extend the lease; control releases automatically after 120 seconds without successful input or renewal.

To interact with mouse-enabled TUIs, call `send_mouse(tab, column, row, button)` after taking over a tab. `column` and `row` are 1-based terminal cell coordinates, and `button` can be `left`, `middle`, or `right` (defaults to `left`). The target TUI must have mouse tracking enabled, and **Settings → Behavior → Forward mouse reporting** must be turned on in MuseTerm. X10 encoding supports up to column/row 223 and returns an explicit error if exceeded; SGR-pixel mode sends pixel coordinates centered on the target cell. This tool sends terminal mouse reports and does not move or click the macOS system cursor.

Other stdio-compatible MCP clients can also configure `$HOME/.local/bin/museterm` as the command with `mcp` as the argument. For agent status and pending attention details, see [Session Events & Agent Integration](docs/AGENT_STATE_EVENTS.md).

## Core Capabilities

- **Multi-Tab Terminal**: Keyboard shortcuts to create, switch, and close tabs; jump directly with `Cmd+1` through `Cmd+9`, or cycle with `Cmd+Shift+[` / `]`.
- **Project Grouping & Split Panes**: Horizontal/vertical splits with independent focus, resizable ratios, moving, and restoration; resizable sidebar width (`220–420pt`) saved automatically.
- **Decoupled UI & Runtime (Zero-Disruption Upgrades)**: Terminal PTYs are hosted by an independent background runtime; upgrading the UI does not restart the core, preserving all tabs, splits, and sessions across relaunches. WillDeep native status, pending attention, and CLI/MCP waits share the same session identity.
- **Native Inline Images**: Kitty Graphics Protocol, iTerm2 Inline Images, and Sixel, with configurable per-tab cache budgets.
- **Image & Markdown Sidebar Preview**: Standalone preview window, zoom, source toggle, and `museterm preview` / MCP entry points. [Preview Guide](docs/MEDIA_PREVIEW.md)
- **SSH Host Manager**: Multi-hop jump hosts, per-host keys, and post-connect startup commands; imports `Host` entries from `~/.ssh/config` with `Include` expansion and `glob` matching.
- **Floating Terminal Panels**: Detach any running tab into a borderless floating panel with live process persistence—pin on top, return to main window, or close.
- **Command Search & Diagnostics**: Structured command blocks, first diagnostic line for failed commands, filter tokens like `risk:dangerous`, and AI Explain.
- **Tasks & Ports Panel**: Local listening port scanner, process search, PID inspection, and quick-insert actions for port scans, process lists, `SIGTERM`, and `SIGKILL`.
- **AI Natural-Language Command Assist**: Double-tap `Control` inside any terminal to bring up the bottom input bar; describe goals in plain language (e.g., "find files larger than 20MB") to generate command candidates with context, explanations, and risk levels—filled without auto-executing.
- **Runbook Export & Replay**: Turn command blocks into Markdown, generate parameterized replay scripts, redact sensitive output, and confirm step by step.
- **40 Themes**: Catppuccin, Tokyo Night, Rosé Pine, Gruvbox, and more, with synchronized ANSI 16-color palettes.
- **Safety Guards**: Multi-line paste confirmation, dangerous-command rules, and right-click selection menu (Copy / Escape / AI Explain).
- **CLI / MCP Tool Bridge**: Read-only by default; writes require per-client Keychain pairing. AppleScript support for tab operations and synchronous execution.
- **Automatic Updates**: Sparkle 2 signed appcast.

## Running Locally

1. Open `museterm.xcodeproj`
2. Select the `museterm` scheme
3. Run in Xcode

## Common Operations

If you checked **Do not ask again** when closing a running tab, macOS saves that preference locally. To restore the close confirmation dialog, run:

```bash
defaults delete im.some.museterm terminal.skipRunningTabCloseConfirmation
```

## Version

Current version: `v1.274.4`

For upgrading from older versions and preserving live sessions, see the [Upgrade Guide](docs/UPGRADING_QTERM_RUNTIME.md).

For session events, agent status, pending-item aggregation, and CLI/MCP conditional waits, see [Session Events & Agent Integration](docs/AGENT_STATE_EVENTS.md).
