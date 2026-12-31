---
title: "Connect Claude Code to a Mac terminal with MCP"
nav: "Claude Code and MCP"
order: 1.3
description: "Register MuseTerm as a local MCP server in Claude Code, verify read access and try a controlled handoff in one disposable terminal tab."
---

Running Claude Code inside a shell and giving it control of a second, already open terminal are separate tasks. For the first, launch Claude Code in a normal tab. For the second, use the MuseTerm Model Context Protocol (MCP) server. The [24-second handoff recording](https://museterm.app/terminal-handoff.html) shows what happens to the keyboard.

## Register a project-local connection

Use a practice directory with no secrets and an existing Claude Code installation. Close sensitive sessions before granting read access. Even listing tabs can reveal project names.

1. In MuseTerm for Mac, open **Settings → MCP & command line** and choose **Install CLI**.
2. In the practice directory, register the local command with Claude Code.

       claude mcp add --transport stdio museterm -- "$HOME/.local/bin/museterm" mcp

3. Start Claude Code in the same directory. Run `/mcp` and look for **museterm**. This command uses Claude Code’s default local scope. See [Claude Code’s MCP guide](https://code.claude.com/docs/en/mcp) for other scopes.

If registration succeeds but the server does not connect, check the CLI path, confirm MuseTerm is open and restart the client after reinstalling the CLI. A registration in another project may be out of scope.

## Test read access first

Open a fresh local tab and run `printf 'MuseTerm practice tab\n'`. Identify that tab unambiguously. Leave **Allow paired clients to write** off. Ask the agent to read that tab only and repeat the marker without entering any commands. Stop if the tab identity is unclear. Content read by a connected client may reach its model provider.

## Try one write and take control back

Only if you want to test input, enable **Allow paired clients to write** and choose **Pair museterm CLI**. Pairing permits writes beyond the test command. Use a trusted client and review its tool requests.

Ask it to take control of the practice tab, run `pwd` once, and release the tab. The input lock should appear during control. Choose **Unlock and take control** if you want to intervene. A process already running can continue, so check for a prompt before typing.

Turn paired writes off after the test. If you no longer need the connection, run `claude mcp remove museterm` in the practice directory and verify the result with `/mcp`.
