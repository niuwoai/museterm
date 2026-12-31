---
title: "Schedule SSH checks and export client reports"
order: 3
description: "Set up recurring checks in the Ops preview and prepare an update for a client."
---

## Set a schedule

1. [Verify a manual check](02-checks.md) first. The SSH account must work without an interactive password prompt for unattended runs.
2. Under **SSH Hosts**, open **Clients & schedules**. Choose **New client group** and assign the relevant hosts.
3. Choose **New schedule**. Review the hosts, checks and time in your Mac’s local time zone. Approve automatic connections and enable the schedule.
4. Check the next run time. Verify the result after the first scheduled run.

## Keep checks running after quitting

In **Background**, select **Enable background checks** and approve the login item in System Settings if prompted. Stay logged in and keep the Mac awake. MuseTerm skips checks that are more than five minutes late. After sleep, run a manual check to fill a gap.

## Follow up on alerts

Use a separate notification destination for each client. Check the recipient before enabling it. External notifications include timing, an event reference and summary counts or schedule status. A repeated issue may be suppressed. Look for a verified healthy reading before closing an incident.

## Share a report

Open **History & reports**, select a completed run and review the client, host aliases and findings. Choose **Export HTML…** and inspect the saved file before sharing it. The [sample report](https://museterm.app/report.html) shows how an incomplete check appears alongside healthy hosts.

For scheduled reports, set **Report branding** for the client and turn on local HTML saving. Automated reports use numbered hosts and omit AI advice. **Show report** opens the saved file. If it is missing, check the run status and the folder’s write permissions.
