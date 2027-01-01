---
title: Privacy Policy
order: 1
updated: January 2, 2027
description: What stays on your Mac, which services receive data, and how to manage or delete it.
---
## Who operates MuseTerm

**杭州若然科技有限公司** operates this website, the MuseTerm Mac app and its optional Ops features. We are the data controller for MuseTerm’s own analytics and diagnostics. For privacy questions or to exercise your rights, email [support@museterm.app](mailto:support@museterm.app). Please do not include passwords, private keys or terminal logs.

MuseTerm 和 some.im 均由**杭州若然科技有限公司**运营。客户端安装和使用统计由本公司通过 some.im 接收，处理和访问均在中国大陆。1.298.0 仅在主动同意后发送一次安装统计，详细行为统计已暂停。安装统计和独立的性能报告可在「设置 → 行为」中关闭或删除。拒绝共享不影响终端使用。如需查询、更正或删除个人信息，或撤回同意，请联系 [support@museterm.app](mailto:support@museterm.app)。

## Services that receive information

- **Mac installation and usage statistics.** We operate both MuseTerm and some.im. Our service at og.niuwoai.com receives statistics directly from your Mac after you opt in. We process and access these statistics in mainland China, including the gateway, logs and backups. If you use MuseTerm elsewhere, your Mac sends the events to China.
- **Website hosting and downloads.** Railway serves website requests. The download host at img.niuwoai.com delivers Mac installers. These requests include network information such as your IP address.
- **Website analytics.** We use Google Analytics and our own Umami server only with your permission. Neither receives the Mac installation ID.
- **Support.** Cloudflare routes email sent to our support address. Your email provider and ours process the sender address, message and any attachments to deliver your request.

The location described for Mac installation and usage statistics does not apply to the website, email or services you configure yourself.

## Website and browser demo

Railway serves the site. Requests may include your IP address, browser, time, requested path and response status. Railway and any network provider handling the request may process logs to deliver pages, investigate failures and prevent abuse. Downloads come from the MuseTerm distribution server at img.niuwoai.com.

The demo reads an imported snapshot in browser memory. It does not upload it or save it in browser storage. Reload to clear the view. Downloaded or printed files remain wherever you saved them.

## Optional website analytics

If you select **Allow**, we measure visits and Mac download clicks with Google Analytics and self-hosted Umami on eligible pages at museterm.app. Google receives the page title and canonical page address, usage events, browser and device information, cookie identifiers and network information such as your IP address. We do not enable Google advertising features.

Our Umami server at stats.niuwoai.com receives the canonical page path, site name, an optional referring origin and the download event name when you click a Mac installer link. Requests include network and browser information such as IP address and user agent. We do not send form values or an individual user ID to Umami. Our Umami integration sets no cookies. We exclude the developer tools, agent kit pages, interactive demo and sample report from both services.

With your permission, we also measure which campaigns bring visitors and lead to Mac download clicks. We accept only preapproved public labels for source, medium, campaign, content and term (utm_source, utm_medium, utm_campaign, utm_content and utm_term). We add these labels to the path sent to Umami and pass them separately to Google Analytics. After you allow analytics, we remove query parameters from the address bar before loading Google Analytics. We exclude other link parameters, URL fragments and free-form search terms from our analytics reports.

We use session storage in this tab to carry approved labels to other eligible pages for up to 30 minutes. A new tagged visit replaces them. We discard expired labels on the next check. Declining clears them in this tab. This limit applies to the browser's campaign labels. It does not delete reports already received by either service.

Select **Decline** to use the site without analytics. We store your choice in this browser when possible. Google Analytics cookies have a lifetime of 180 days that can renew on visits. Open **Cookie settings** at the bottom of this page to change your choice. Declining stops future measurement by both services and removes our analytics cookies. It does not erase previously collected data. See [how Google processes partner site data](https://policies.google.com/technologies/partner-sites).

We are comparing two homepage designs through January 29, 2027. The page can show either version without using analytics. If you allow analytics, we remember the version (A or B) in local storage and tell Google Analytics which version you saw and whether you clicked the Mac download on the homepage. Declining clears the saved version. After the test ends we clear it when you next visit a page with analytics settings.

With your permission, we count clicks on the Mac download link. A click cannot tell us whether you installed the app. For referrals from 83d.me, willdeep.com, torows.com, some.im, GitHub, Google.com and Bing.com, we pass only the referring site’s origin when available. We omit its path, query and fragment. The calculators run locally without analytics or form submission.

## Terminal sessions and server checks

Your Mac can store profiles, command history, session output, local tools’ snapshots, schedules, client details and reports. Treat these as sensitive. SSH sends commands and data to the hosts you select. Ops keeps up to 100 recent check runs locally. Delete a run in **History & reports**. Delete exported reports and backup copies separately.

Background checks can connect to configured hosts after you quit while the Mac remains awake and logged in. Disable the agent in **Clients & schedules → Background** to stop checks after quitting. Disabling a schedule stops future runs of that schedule.

## Optional connections

- **AI and coding tools.** Requests may send prompts, command context or selected findings to your chosen provider. For Ops analysis, inspect the preview before sending. Connected tools can read session data and, with permission, enter commands. Review their privacy settings separately.
- **termBot checks.** If you enable the inspection permission, a request for a supported read-only check can run it automatically in a non-production terminal. For these checks and commands you approve for tracking, termBot sends the command, exit code and up to 6,000 characters of redacted output to your chosen model for analysis. Redaction can miss sensitive data. You can stop waiting in chat or disable the plugin.
- **Mobile access.** Pairing a compatible device can share terminal content with it. Internet access may route session traffic through a relay. Review the paired devices and permissions, and disconnect any you no longer use.
- **Alerts.** Enabled integrations can send event references, times, counts and schedule status to your chosen webhook, Slack, Telegram or email service. Recipients and channel credentials are stored in Keychain. Your provider controls retention of delivered messages.

Never submit secrets or client data to a tool or service without authorization. Redaction may miss sensitive content.

## Optional Mac usage statistics

**One-time installation count.** Starting with 1.298.0, you can allow a single installation count. We ask for permission in every region. MuseTerm honors previous choices, including opt-outs and deletion requests. In 1.297.0, sharing usage statistics required a single opt-in.

**Allow and send** in the bottom bar or enabling **Share a one-time installation count** in Settings allows MuseTerm to send one event to some.im at og.niuwoai.com. Choose **Don’t send** or leave the prompt unanswered to send nothing. The event contains a random installation ID, UTC day, app version, a first-open or existing-installation flag estimated after consent from whether the first-run guide was scheduled during this launch and an unknown source. We use it to estimate installations. If the guide did not run or you consent on a later launch, we count an existing installation. Opening **Details** shows your Mac’s region setting locally. We do not send that setting, look up your location or treat it as permission to share.

**Detailed usage statistics are paused in 1.298.0.** This version discards queued activity on upgrade and does not collect or send daily activity, feature use, referrals or trial events. The installation count excludes commands, output, server addresses, file paths, credentials, license keys, chat content and hardware identifiers. Network infrastructure processes IP addresses to handle and rate-limit requests.

The statistics table stores a hash of the random ID. If you opted in on 1.297.0, previously received events may include download source, daily activity, feature use, trial and activation flags linked by that hash for aggregate reports. You can delete those records in this version. Daily records are scheduled for deletion after 120 UTC days. The dashboard shows aggregates. Offline events can be retried for up to seven days.

In **Settings → Behavior**, switch off **Share a one-time installation count** to discard an unsent event. Declining does not affect terminal features. The local ID remains available for deletion. Choose **Delete usage statistics…** to turn sharing off and request deletion for this installation. If offline, reopen the app when online so it can retry. After confirmation the app drops the ID. The service keeps a hashed deletion marker for eight days to block late uploads. Delete before clearing app preferences, as losing the ID prevents matching this installation to its records.

## Updates and performance reports

Update checks contact some.im with the application name, platform and release channel. **Share performance reports** defaults to off in 1.298.0. Explicit preferences are retained. In 1.297.0 this setting defaulted to on.

When sharing is on, sustained high CPU use can trigger a diagnostic report to some.im at og.niuwoai.com. Each report includes a report ID, a separate random installation ID, app and system versions, architecture, language, timing, CPU measurements, memory footprint when available, foreground or background state and redacted call stacks. We use these reports to diagnose performance issues. The service schedules reports for deletion based on the configured diagnostic retention period, which defaults to 30 days. The report is designed to exclude terminal commands and output.

To stop sharing, turn off **Share performance reports** in Settings. **Delete shared reports…** turns off sharing and requests deletion of reports associated with this installation. If the request fails, retry while online.

## Billing and activation

When paid plans open, Creem will act as merchant of record and process checkout, tax, receipts, renewals and refunds. See [Creem’s privacy policy](https://www.creem.io/privacy). MuseTerm does not collect your full card number. Creem may share order, customer and subscription details with us for fulfillment and support.

The Mac saves the license key in Keychain. Creem receives the key and a random device identifier for activation. Our subscription service receives a license ID for access checks. Its records contain license and subscription IDs, plan, status and timing. It does not need SSH credentials, host lists or inspection reports.

## Use, storage and your choices

We rely on your consent for optional website analytics and, in 1.298.0, for installation counts and performance reports. Each has its own control. You can withdraw consent at any time using the controls above. Withdrawal stops future collection and does not affect the lawfulness of processing before withdrawal.

We use information to provide requested features, maintain reliability, answer support requests, secure the service and meet legal obligations. We do not sell personal information. Our providers may process it outside your country. We may disclose information when legally required or to protect users and the service.

Support messages and billing records are retained as needed for support, access verification, fraud prevention, disputes and applicable recordkeeping obligations. Local data remains under your control. Removing the app may leave files or Keychain records behind.

Where applicable, you can request access, correction, deletion, restriction or portability of your information, object to processing or withdraw consent. Email us with enough information to locate the relevant record. We may need to verify your identity. You may also lodge a complaint with your local data protection authority. We will publish changes here with a revised date.
