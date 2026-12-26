# AGY Optimizer (`@niuwoai/museterm-agy-optimizer`)

Official MuseTerm plugin for Antigravity CLI (`agy`). Version `0.5.0-rc1` was updated on 2026-12-27.

## Compatibility and setup

Use a MuseTerm build matching `>=1.279.0-rc1 <1.279.0 || >=1.279.1-rc1`. This includes the patched `1.279.0-rc1` and later candidates in that series, plus builds from `1.279.1-rc1` onward. The previously shipped `1.279.0` release cannot load this manifest.

Enable **AGY Optimizer** in MuseTerm's plugin settings. The plugin uses the same three permissions as `0.3.0` — `palette`, `agent.auto_respond` and `agent.key_remap`. Users who already approved all three can upgrade without a new permission prompt. Run **AGY Optimizer status** from the command palette to check your settings.

## Approvals and reminders

With MuseTerm auto-respond and `enable-auto-respond` enabled, the plugin proposes approval for recognized commands, MCP tool calls and file edits or creations in local `agy` sessions. File approvals can include paths outside the workspace. Turn off MuseTerm auto-respond to review every request manually.

MuseTerm rechecks the live menu before sending the selected affirmative number and Return. Deletions, ambiguous choices and ordinary questions are outside the file approval flow. Shell rules apply to commands and `denied-tools` applies to MCP tools. Neither is matched against a file diff.

MuseTerm manages notifications and desktop pet reminders locally while AGY auto-respond is active. Choose `delay` (default) to wait three seconds and cancel a resolved alert, `suppress` to silence approval reminders, or `off` to allow immediate reminders. This setting requires no `attention.hook` permission.

## Clipboard images

With `enable-image-paste` enabled, paste an image using **Option+V**, **Command+V** or **Ctrl+V**. MuseTerm forwards the first two as Ctrl+V and leaves direct Ctrl+V unchanged. Text-only Command+V keeps its usual behavior.

Click the **Uploading…** thumbnail in the right column to view the image. MuseTerm removes previews as `agy` shows attachments, reports an error or reaches the 20-second preview timeout. The column closes when empty. Check the attachment in `agy` before sending, especially after a timeout. See the [product overview](PRODUCT_OVERVIEW.md) for supported formats, paste history and session limits.

## Development

Use Node.js 22 or newer and Yarn.

```bash
yarn install
yarn test
```

`yarn test` compiles the TypeScript entry point and runs the plugin tests. Use `yarn build` to refresh the files in `dist/` separately.

## License

`LicenseRef-MuseTerm-Proprietary`
