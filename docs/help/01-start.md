---
title: "Install MuseTerm and connect over SSH on Mac"
order: 1
description: "Install the free Mac terminal, add an SSH host, check its fingerprint and diagnose timeouts, changed host keys and permission errors."
---

## Install on a Mac

Using Homebrew? Run `brew install --cask niuwoai/tap/museterm` from the [official tap](https://github.com/niuwoai/homebrew-tap), then open MuseTerm from Applications. For a direct installation, use the steps below.

1. On macOS 13 or later, [download MuseTerm 1.307.0](https://img.niuwoai.com/mac-apps/MuseTerm-1.307.0.dmg).
2. Open the disk image, drag MuseTerm into Applications and launch it from there.
3. The bottom bar asks whether to send a one-time installation count. Choose **Allow and send** or **Don’t send**. Ignoring it sends nothing. Detailed usage statistics are paused. At the shell prompt, type `pwd` and press Return. You should see your current folder. This local session needs no server or AI account.

Want to ask about an error in this tab? [Enable termBot and choose a model](17-termbot.md).

If macOS cannot verify the application, stop and check the source of the download. Send the exact warning to support without sharing account information.

## Connect to a Linux server

Already have OpenSSH profiles? [Import named hosts and review jump hosts](05-ssh-config.md). Otherwise, open **SSH Hosts** in the sidebar. Select **Add host**, enter the host, port and user your administrator supplied, and choose the appropriate authentication method. Save the profile and select **Connect**.

On the first connection, compare the host key fingerprint with one obtained from your administrator. Stop if they differ. Once connected, run `hostname` to confirm the target. Type `exit` to end the remote shell.

## If the connection fails

- **Timeout** usually means the network route, VPN or port needs attention.
- **Permission denied** means the server rejected authentication. Check the username and selected key.
- **Host key changed** requires verification with the administrator. Keep the warning in place until you have confirmed the change.

## Work with a coding agent

Use [Codex CLI with MCP](10-codex.md) to verify a read-only connection. Moving from another app? [Compare a workflow in iTerm2, Warp or Termius](09-compare.md) before moving your profiles.

[Connect Claude Code to MuseTerm](07-claude-code.md) or use a local shell on its own. Grant terminal controls only to a trusted client. While a tool controls a tab, the input lock prevents simultaneous typing. Unlocking restores your keyboard. A running process may continue, so check the terminal output before entering a new command.
