---
title: Privacy Policy
order: 1
description: What stays on your Mac, which services receive data, and how to manage or delete it.
---
Last revised 31 December 2026

## Who this covers

MuseTerm operates this site and provides the Mac terminal and its optional MuseTerm Ops features. For privacy questions or requests, contact [support@museterm.app](mailto:support@museterm.app). The Mac app includes an optional Ops preview.

## Website and browser demo

Railway serves the site. Requests may include your IP address, browser, time, requested path and response status. Railway and any network provider handling the request may process logs to deliver pages, investigate failures and prevent abuse. Downloads come from the MuseTerm distribution server at img.niuwoai.com.

The demo reads an imported snapshot in browser memory. It does not upload it or save it in browser storage. Reload to clear the view. Downloaded or printed files remain wherever you saved them.

## Optional website analytics

If you select **Allow**, we load Google Analytics on public pages at museterm.app to measure visits and engagement. Google receives the page title and canonical page address, usage events, browser and device information, cookie identifiers and network information such as your IP address. We exclude URL query strings and fragments from the reported page address. We do not enable advertising features or load Analytics on the interactive demo or sample report.

Select **Decline** to use the site without analytics. We store your choice in this browser when possible. Analytics cookies have a lifetime of 180 days that can renew on visits. Open **Cookie settings** at the bottom of this page to change your choice. Declining stops future measurement and removes our analytics cookies. It does not erase previously collected data. See [how Google processes partner site data](https://policies.google.com/technologies/partner-sites).

With your permission, we count clicks on the Mac download link. A click cannot tell us whether you installed the app. For referrals from 83d.me, willdeep.com, torows.com, some.im, GitHub, Google.com and Bing.com, we pass only the referring site’s origin when available. We omit its path, query and fragment. The calculators run locally without analytics or form submission.

## Terminal sessions and server checks

Your Mac can store profiles, command history, session output, local tools’ snapshots, schedules, client details and reports. Treat these as sensitive. SSH sends commands and data to the hosts you select. Ops keeps up to 100 recent check runs locally. Delete a run in **History & reports**. Delete exported reports and backup copies separately.

Background checks can connect to configured hosts after you quit while the Mac remains awake and logged in. Disable the agent in **Clients & schedules → Background** to stop checks after quitting. Disabling a schedule stops future runs of that schedule.

## Optional connections

- **AI and coding tools.** Requests may send prompts, command context or selected findings to your chosen provider. For Ops analysis, inspect the preview before sending. Connected tools can read session data and, with permission, enter commands. Review their privacy settings separately.
- **Mobile access.** Pairing a compatible device can share terminal content with it. Internet access may route session traffic through a relay. Review the paired devices and permissions, and disconnect any you no longer use.
- **Alerts.** Enabled integrations can send event references, times, counts and schedule status to your chosen webhook, Slack, Telegram or email service. Recipients and channel credentials are stored in Keychain. Your provider controls retention of delivered messages.

Never submit secrets or client data to a tool or service without authorization. Redaction may miss sensitive content.

## Optional Mac usage statistics

**One-time installation count.** In 1.298.0-rc1, you can allow a single count separately from detailed statistics. No region is approved for automatic counts. MuseTerm honors previous choices, including opt-outs and deletion requests. In 1.297.0, sharing usage statistics required a single opt-in.

**Allow and send** in the bottom bar or enabling **Share a one-time installation count** in Settings allows MuseTerm to send one event to some.im at og.niuwoai.com. Choose **Don’t send** or leave the prompt unanswered to send nothing. The event contains a random installation ID, UTC day, app version, a first-open or existing-installation flag estimated after consent from whether the first-run guide was scheduled during this launch and an unknown source. We use it to estimate installations. If the guide did not run or you consent on a later launch, we count an existing installation. Opening **Details** shows your Mac’s region setting locally. We do not send that setting, look up your location or treat it as permission to share.

**Detailed usage statistics** are off unless you opt in. When enabled, MuseTerm uses the same installation ID to send an optional download source and daily activity flags, including upgrades, return visits, local and SSH terminal use, completed file transfers, Claude Code, Codex, remote control, playbooks, server checks, report exports, trial starts, checkout opens and production license activation. Neither mode sends commands, output, server addresses, file paths, credentials, license keys, chat content or hardware identifiers. Network infrastructure processes IP addresses to handle and rate-limit requests.

The usage statistics database is in mainland China. This location refers to the database only. The statistics table stores a hash of the random ID and keeps daily records for 120 UTC days. Administrators see aggregates. Offline events can be retried for up to seven days. In **Settings → Behavior**, switch off **Share detailed usage statistics** to stop daily reporting or **Share a one-time installation count** to stop both and discard unsent events. Neither setting affects terminal features. The local ID remains available for deletion. Choose **Delete usage statistics…** to turn sharing off and request deletion for this installation. If offline, reopen the app when online so it can retry. After confirmation the app drops the ID. The service keeps a hashed deletion marker for eight days to block late uploads. Delete before clearing app preferences, as losing the ID prevents matching this installation to its records.

## Updates and performance reports

Update checks contact some.im for release information. Starting with 1.298.0-rc1, **Share performance reports** defaults to off. Explicit preferences are retained. In 1.297.0 this setting defaulted to on. Sustained high CPU use can trigger a report with a random installation ID, app and system versions, architecture, language, timing, CPU measurements, foreground or background state and redacted call stacks. The report is designed to exclude terminal commands and output. The reporting service uses the niuwoai.com infrastructure for diagnostics.

To stop sharing, turn off **Share performance reports** in Settings. **Delete shared reports…** turns off sharing and requests deletion of reports associated with this installation. If the request fails, retry while online.

## Billing and activation

When paid plans open, Creem will act as merchant of record and process checkout, tax, receipts, renewals and refunds. See [Creem’s privacy policy](https://www.creem.io/privacy). MuseTerm does not collect your full card number. Creem may share order, customer and subscription details with us for fulfillment and support.

The Mac saves the license key in Keychain. Creem receives the key and a random device identifier for activation. Our subscription service receives a license ID for access checks. Its records contain license and subscription IDs, plan, status and timing. It does not need SSH credentials, host lists or inspection reports.

## Use, storage and your choices

We use information to provide requested features, maintain reliability, answer support requests, secure the service and meet legal obligations. We do not sell personal information. Our providers may process it outside your country. We may disclose information when legally required or to protect users and the service.

Support messages and billing records are retained as needed for support, access verification, fraud prevention, disputes and applicable recordkeeping obligations. Local data remains under your control. Removing the app may leave files or Keychain records behind.

Where applicable, you can request access, correction, deletion, restriction or a copy of your information, object to processing or withdraw consent. Email us with enough information to locate the relevant record. We may need to verify your identity. You may also contact your local data protection authority. We will publish changes here with a revised date.
