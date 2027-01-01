---
title: "termBot AI terminal assistant for Mac"
nav: "Chat with termBot"
order: 1.005
updated: "January 1, 2027"
description: "Use termBot in MuseTerm to switch terminal tabs, explain shell errors and compare SSH output on macOS. Review suggested commands before you run them."
---

## Enable termBot in MuseTerm

1. [Install MuseTerm for Mac](01-start.md). The 1.307.0 download includes termBot 0.5.0. The plugin is off by default.
2. Make sure Bun or Node.js is available. If MuseTerm cannot find your runtime, check **Settings → Plugins**.
3. Open **Plugin Center**, find **termBot · Tab assistant**, review its permissions and enable it.
4. Click the chat icon in the right sidebar. For AI answers, configure a provider in MuseTerm’s AI settings, then select a model below the message box. Your provider may charge for requests.

You can also detach the chat into a separate window and dock it again without losing the conversation or your draft.

## Switch tabs and ask what failed

Open two local tabs with no private data. In the second tab, run `ls /example-missing-folder` to produce a harmless error if that folder does not exist. Return to the first tab and try these prompts in order.

1. **“Switch to tab 2”** selects your second tab locally. Switching alone sends no terminal output to the model.
2. **“What went wrong here?”** shares redacted context from the current tab. Look for an explanation of the missing directory.
3. **“How do I check my current directory?”** continues the conversation. Review any command suggestion before using it.

Switch tabs manually and “here” follows your selection. To return to the earlier topic, ask about the previous tab. termBot tracks tabs by ID, so closing a neighboring tab does not change which session it remembers.

## Compare output from two SSH sessions

Suppose a service starts on staging but fails in production. Open both [SSH sessions](05-ssh-config.md), check the visible output for secrets and ask **“Compare tabs 1 and 2”**. Replace the numbers with the positions of your own tabs. You can also select up to four tabs in the chat panel and ask a specific question, such as “Which host reports a port conflict?”

Check the attached tabs before each follow-up. Remove tabs you no longer want to share. To clear the conversation and pending suggestions, start a new chat.

## Run a read-only check

After upgrading, review the new inspection permission in Plugin Center. With one idle, non-production Bash or Zsh tab, ask **“Check disk usage”** or **“Read README.md”**. The built-in plugin runs a fixed check and sends the redacted result to your chosen model. Expand the result in chat to see the command output and exit code. Tables scroll horizontally inside the chat.

Checks require shell integration. For SSH, enable remote command tracking. The automatic checks cover disk usage, the working directory, uptime and the first 4,096 bytes of selected files, including README.md and /etc/os-release. Production tabs require manual review.

## Review a command before running it

Check the destination tab, host and existing input. Confirm the suggestion in MuseTerm to fill the command into the terminal. You can edit or discard it. **Press Return yourself** when you are ready to run it.

The confirmation dialog indicates whether termBot will analyze the result. For tracked commands, the model receives the exit code and up to 6,000 characters of redacted output. Editing the line cancels capture. **Stop waiting** ends capture without interrupting the command. Waiting expires after three minutes.

## What does the AI model receive?

For terminal questions, the selected model can receive redacted screen excerpts of up to 3,000 characters per tab, snippets of the last two commands, exit codes and tab context such as the session type and environment. It can also receive up to five recent exchanges about the same tabs.

Redaction can miss secrets. Use a clean tab for sensitive work and review your provider’s data policy. For a local preview with sample output, [try the termBot demo](https://museterm.app/index.html#termbot).
