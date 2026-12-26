# Changelog

## [0.5.0-rc1] - 2026-12-27

### Fixed

- Restore the three permissions from `0.3.0` so users who already granted them can upgrade without another permission prompt. MuseTerm now applies `approval-reminder-mode` locally.
- Set the supported MuseTerm range to `>=1.279.0-rc1 <1.279.0 || >=1.279.1-rc1` to exclude the incompatible `1.279.0` release.
- Skip unknown approval kinds and deletion requests. The host rechecks the active file edit or creation menu before sending a response.
- Restrict upload previews to clipboard image pastes targeting Ctrl+V. The compatible host tracks consecutive pastes separately and clears stale previews on failure, timeout or session changes.

## 0.5.0

- Support `approvalKind: "file"` for `agy` file edit and file creation approval prompts (`Accept this file edit?`, `Create this file?`, etc.).
- Enable `galleryUploadPreview: true` on `agy-image-paste` (`Option+V`) and `agy-command-image-paste` (`Command+V`) so MuseTerm shows the pasted clipboard image in the right gallery column with an uploading indicator until `agy` finishes attaching it in the TUI.

## 0.4.0

- Add `attentionHooks` (`agy-approval-reminder`) to delay or suppress notification and desktop pet alerts while auto-respond is active.
- Add `Command+V` to `Ctrl+V` clipboard image paste remapping alongside `Option+V`.
