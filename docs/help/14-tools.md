---
title: "SSL renewal and Linux load calculators"
nav: "Free calculators"
order: 2.5
description: "Calculate a certificate renewal deadline in UTC or normalize Linux load averages by CPU count. Both calculators run in your browser with no upload."
---

Use the expiry timestamp from [OpenSSL](13-tls.md) or the three load averages from a server you manage. Only numbers and dates are needed. The tool has no server connection, never runs shell commands and does not save your entries.

Browse [SSH, Docker, cron and other developer tools](https://museterm.app/tools.html).

## What these numbers mean

The certificate reminder subtracts whole 24-hour days from the supplied UTC expiry. A negative time remaining means the certificate has expired. Check the host clock and the certificate actually served to clients before taking action.

For Linux, divide each load average by the number of online processors. A load of 5 on four processors gives a ratio of 1.25, or 125%. Linux load also reflects tasks waiting in uninterruptible sleep. CPU utilization alone cannot explain that number. Container quotas can change which processor count is meaningful.

Learn [how MuseTerm Ops interprets a check](08-linux-checklist.md) and [try a sample alert](https://museterm.app/demo.html).
