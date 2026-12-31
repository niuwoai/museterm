---
title: "Read Linux server health checks and recovery alerts"
order: 2
description: "Follow one incident through a repeat alert and recovery, then run an authorized check from the Ops preview."
---

## Try it without a server

1. Open the [interactive demo](https://museterm.app/demo.html) and choose **Northwind**.
2. Select **Run sample checks**. At 09:00 the disk on api-02 is 94% full.
3. Select **Repeat check**. At 95% the issue remains open and the repeated alert is suppressed.
4. Select **Confirm recovery**. The disk returns to 68%. A timeout on web-04 still needs attention.

The demo uses sample data. It never connects to your network. If you import a compatible snapshot, reload the tab to clear it.

## Check a real host in the Ops preview

First [verify the SSH profile](01-start.md). Under **SSH Hosts**, open **Server health checks**. Start with one host. Choose only the checks you need, review **Commands to run** and select **Start run**.

Check disk space, memory and load first. Add Docker or Nginx checks only where those services are expected. For a certificate check, supply the absolute path to a readable public certificate file on the server. See the [Linux health check reference](08-linux-checklist.md) for what each result proves.

## Understand incomplete readings

An incomplete result means MuseTerm could not verify the condition. Check the network, required tools and read permissions before retrying. Avoid granting administrator privileges just to silence a warning.

In **History & reports**, compare the findings with a previous run. To request an AI explanation, configure a provider, review the evidence and select **Send previewed data and analyze**. Verify the suggested explanation yourself. This analysis does not execute commands.
