# MuseTerm AI Sidecar Chat (`@niuwoai/museterm-sidecar-chat`)

A reference **TypeScript + Bun** Sidecar plugin for MuseTerm demonstrating both Sidecar panel modes:

1. **Native SwiftUI Chat Sidecar (`kind: "chat"`)**:
   - Runs pure TypeScript (`src/index.ts`) directly on Bun inside MuseTerm's Seatbelt sandbox — no build step required.
   - Proxies streaming LLM chat through MuseTerm's configured AI Provider & Model (`host.ai.streamChat`) without ever seeing API keys.
   - Optionally attaches redacted context from the active terminal tab (`host.terminal.getContext`).
   - Extracts suggested single-line commands from replies and attaches one-click **Fill** actions routed through MuseTerm's confirmation gate (`host.terminal.fill`).
   - Persists chat history in isolated per-plugin storage (`host.storage`).

2. **Sandboxed Local WebView Sidecar (`kind: "webview"`)**:
   - Renders `web/index.html` inside a non-persistent `WKWebView` with strict CSP and local-only navigation.
   - Exchanges messages between the HTML UI (`window.museterm.postMessage` / `onMessage`) and the Bun worker (`onWebMessage` / `host.ui.postWebMessage`).

## Install into MuseTerm

- **From folder (dev mode)**: Open **Settings → Plugins**, click **Install Local Folder…**, select `examples/museterm-sidecar-chat`, review permissions, and enable.
- **From ZIP**: Zip this directory (`zip -r museterm-sidecar-chat.zip examples/museterm-sidecar-chat`) and drag-and-drop it into **Settings → Plugins** (or click **Install ZIP…**).
