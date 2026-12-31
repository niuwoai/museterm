---
title: "Use Codex CLI with a Mac terminal over MCP"
nav: "Codex CLI and MCP"
order: 1.4
description: "Connect Codex to a visible MuseTerm tab over local stdio. Test a read-only marker, handle an input lock and remove the connection when finished."
---

You can start `codex` directly in a normal MuseTerm shell. Add MCP when you want Codex to inspect a different tab that is already open. The second workflow can expose terminal history to a client and its model provider. Close sensitive sessions first.

## Register the local command

This example assumes Codex CLI is installed. In MuseTerm, open **Settings → MCP & command line** and select **Install CLI**. Confirm the executable exists before registering it.

    test -x "$HOME/.local/bin/museterm" && printf 'CLI ready\n'
    codex mcp list

If an entry called `museterm` already exists, inspect it with `codex mcp get museterm` and keep its existing configuration. For a new registration, use the [Codex MCP command syntax](https://developers.openai.com/codex/mcp/).

    codex mcp add museterm -- "$HOME/.local/bin/museterm" mcp
    codex mcp get museterm

Restart Codex and open `/mcp` to check the available tools. Treat this as a persistent registration. A different project directory alone does not isolate it.

## Verify the tab without typing into it

Leave **Allow paired clients to write** off. In a disposable local tab, run the following command yourself.

    printf 'local test 824\n'

Ask Codex to read the last output of that tab without running commands and report the number. It should return **824**. If the tab is ambiguous, stop and identify it before sharing any more output. If registration works but the tools do not appear, check that MuseTerm is running and the registered executable still exists.

## Give back the keyboard

For a write test, review the [pairing steps](07-claude-code.md) and use a trusted client. Ask it to take control of the practice tab, run `pwd` once and release control. Pairing permits more than this one action. **Unlock and take control** restores keyboard input. Inspect the tab before typing because a running process may continue.

Turn paired writes off when finished. If you created the registration for this exercise, remove it with `codex mcp remove museterm` and confirm with `codex mcp list`. See the [24-second handoff recording](https://museterm.app/terminal-handoff.html) for the visible lock and release.
