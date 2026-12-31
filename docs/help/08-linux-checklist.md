---
title: "Linux health checks over SSH: a results checklist"
nav: "Linux check reference"
order: 2.1
description: "Interpret disk, inode, memory, load, Docker, Nginx and TLS expiry readings. See the limits of each probe before writing a client report."
---

The MuseTerm Ops preview runs checks through an authorized SSH session. A result describes one observation on one host. Before you report a service as healthy, check what the probe actually measured. You can [follow a sample incident](02-checks.md) without a server.

## Disk space, inodes and memory

Disk and inode checks cover the root filesystem `/`. A separate volume mounted at `/data` can run out of space while the root check passes. Confirm where the application writes its files. A host can also have free bytes and run out of inodes when it stores many small files.

Memory use is calculated from **MemTotal** and **MemAvailable** in `/proc/meminfo`. With 8 GiB total and 2 GiB available, the result is 75%. Each of the three resource checks requests review at 90% or higher.

## System load over three windows

Ops divides each load average by the number of online processors. With four processors and a one-minute load of 5, the normalized reading is 125%. A value of 100% or more triggers review. This is a load ratio, not CPU utilization. Compare the one-, five- and fifteen-minute windows to distinguish a short spike from sustained pressure.

## Docker and Nginx

Follow the [Docker state walkthrough](11-docker.md) or the [Nginx worker and HTTP checks](12-nginx.md) to verify an alert by hand.

The Docker check reads the local daemon through `/var/run/docker.sock`. It counts paused, restarting, dead or unhealthy containers and nonzero exits. A completed one-off job with exit code zero is treated differently from a crash. If no containers are running and no issues are counted, the result explicitly warns about the absence of running containers.

The Nginx check looks for active worker processes. Finding none calls for review. Finding workers leaves HTTP routing, upstream availability and response content untested. Check the intended service separately before calling an outage resolved.

## TLS certificate expiry

Use the [OpenSSL commands](13-tls.md) to read a public certificate. Enter its expiry time in the [renewal calculator](14-tools.md) to plan the next check.

The certificate probe reads a public certificate file on the server with OpenSSL. It requests review when 30 days or fewer remain. A renewed file can coexist with an older certificate still served by a proxy. Verify the certificate seen by clients separately. Never provide a private key as the input.

## Write down the limits of the evidence

For a missing tool, unreadable file or timeout, record the missing observation and arrange a recheck. Avoid expanding a user’s permissions just to obtain a passing status. In the sample report, a useful update is “Disk use on api-02 returned to 68%. The latest check on web-04 timed out, so its state remains unknown.”

[Schedule the next check and export a client report](03-schedules.md) or [try the recovery step](https://museterm.app/demo.html#recover).
