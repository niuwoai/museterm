# MuseTerm agent starter kit

Use a visible Mac terminal tab with Codex CLI or Claude Code. This kit contains a read-only skill, setup examples and three prompts. It does not install software, change permissions or create network listeners.

## 1. Prepare a practice session

Install [MuseTerm for Mac](https://museterm.app/). In Settings → MCP & command line, select Install CLI. Leave paired writes off. Close sensitive sessions, use a disposable local project, and approve only the data you intend to share. Even read access can expose output to your client and its model provider.

Review `check.rb` before running `ruby check.rb` from this folder with Ruby 3.1 or newer. It starts the default CLI over stdio, initializes MCP and checks the advertised tool names. It never calls a tool. A passing check verifies the protocol, not access to any particular tab.

## 2. Choose one client

Check existing registrations before adding one. If museterm is already registered, inspect it and preserve its configuration. Use your practice directory for Claude Code. Codex registrations can persist across projects.

### Codex CLI

    codex mcp list
    codex mcp add museterm -- "$HOME/.local/bin/museterm" mcp
    codex mcp get museterm

### Claude Code

    claude mcp list
    claude mcp add --transport stdio museterm -- "$HOME/.local/bin/museterm" mcp
    claude mcp get museterm

Alternatively, use the relevant snippet under `examples/`. Replace the sample absolute path before merging just the museterm entry into an existing configuration. Never overwrite other servers. Restart the client and inspect /mcp.

## 3. Practice a read-only handoff

Open a fresh local tab and run `printf 'demo-824\n'` yourself. Use the first prompt in [prompts.md](prompts.md). Expect 824. Do not enable writes to troubleshoot a failed read.

For optional skill discovery, review and copy the entire `museterm-readonly` directory into your project’s `.agents/skills/` for Codex or `.claude/skills/` for Claude Code. Keep any existing copy until you have compared the two. The skill guides the client. Enforce permissions separately in MuseTerm.

## 4. Disconnect

If you created a registration here, remove it with `codex mcp remove museterm` or `claude mcp remove museterm` in the same scope. Confirm with the corresponding list command. Remove the skill copy you added if no longer needed.

[Codex guide](https://museterm.app/help-codex.html) · [Claude Code guide](https://museterm.app/help-claude-code.html) · [Recorded handoff](https://museterm.app/terminal-handoff.html)
