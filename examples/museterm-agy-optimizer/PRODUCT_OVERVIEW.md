# AGY Optimizer

Version `0.5.0-rc1` · Updated 2026-12-27

AGY Optimizer helps people using Antigravity CLI in MuseTerm handle approval prompts and see when a pasted image is still uploading.

## Runtime and permissions

The manifest targets MuseTerm `>=1.279.0-rc1 <1.279.0 || >=1.279.1-rc1`. The older `1.279.0` release lacks the required host support. The same plugin package can be bundled with MuseTerm or installed locally.

| Permission | Purpose |
| --- | --- |
| `palette` | Show the current settings through **AGY Optimizer status**. |
| `agent.auto_respond` | Return an approval or skip proposal for a recognized AGY prompt. |
| `agent.key_remap` | Declare clipboard image shortcuts and opt into the host's preview. |

These match the grants in `0.3.0`. Existing users who confirmed all three retain their authorization. New installations require the usual permission confirmation.

## Approval decisions

MuseTerm reads the live terminal, identifies the approval kind and owns all keyboard input. The plugin's `proposeAutoRespond` returns `approve` or `skip`. Both the host setting and the plugin's `enable-auto-respond` preference control this workflow.

- **Commands** use MuseTerm's risk checks and command denylist.
- **MCP tools** use the host's tool policy and the optional `denied-tools` list. Separate entries with commas or newlines.
- **Files** cover editing and creating files, including files outside the workspace. When a long diff hides the path, the host can use the explicit approval question as the subject and compare the visible menu and diff again. Command and tool filters do not inspect file contents.

Deletion prompts, ordinary questions and unsupported approval kinds are excluded. MuseTerm checks for a local shell, an eligible session and a selected affirmative option. It skips SSH and attach-only sessions, foreign control leases, active file transfers, occupied tunnels and shortcut playback. A changed file prompt cancels the pending response. The host sends only the selected number and Return.

## Reminders

When this plugin is the active AGY provider, MuseTerm reads `approval-reminder-mode` locally for approval notifications and desktop pet alerts. No reminder data is passed to the plugin through an attention hook.

| Mode | Behavior while auto-respond is active |
| --- | --- |
| `delay` | Wait three seconds and cancel the alert if the approval clears. This is the default. |
| `suppress` | Silence approval alerts when explicitly selected. |
| `off` | Allow immediate reminders. |

## Image previews

The `enable-image-paste` preference defaults to on. In a local AGY session, both image remaps declare `when: "clipboard_image"`, `to: "control+char:v"` and `galleryUploadPreview: true`. Direct Ctrl+V also triggers a preview. Repeated key events, input method composition, SSH sessions and attach-only sessions do not start previews.

MuseTerm accepts decodable PNG, TIFF, JPEG, GIF, HEIC and WebP clipboard data up to 20 MiB for preview. The host may save eligible images in local paste history. The 120-point right column shows a clickable thumbnail, a spinner and **Uploading…**. Uploading items have no delete button.

The host compares AGY's visible attachment indicators with the screen before the paste. It retires consecutive previews in paste order and avoids counting a chip and its summary twice. A new upload error or a 20-second timeout also dismisses a preview. Leaving the foreground, changing AGY runs, ending the process or joining the native OSC 7771 gallery clears pending previews. An empty column collapses.

Preview removal alone cannot confirm that an upload succeeded. Check the AGY attachment list if the terminal layout changes or an upload takes longer than 20 seconds.

## Development

With Node.js 22 or later and Yarn installed, run `yarn install` followed by `yarn test`. The test command compiles `src/index.ts` and exercises the manifest and plugin decisions. Use `yarn build` to regenerate `dist/index.js` and `dist/index.d.ts`. MuseTerm's Swift tests cover terminal parsing, key handling, reminder policy and gallery lifetime.
