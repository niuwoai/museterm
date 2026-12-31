---
title: "Docker health checks over SSH: read container states"
nav: "Docker container states"
order: 2.2
description: "Distinguish a completed job from a restart loop or a failing Docker health check. Compare the local daemon with the MuseTerm Ops preview."
---

A log collector that exits every minute can look healthy between restarts. A backup job that stopped after finishing can be perfectly healthy. Start with what each container is supposed to do.

## List the right containers

Connect to an authorized host and confirm its name. The [Docker container list](https://docs.docker.com/reference/cli/docker/container/ls/) normally shows running containers. Include stopped jobs and specify the local Unix socket to match the Ops preview.

    hostname
    docker --host unix:///var/run/docker.sock ps -a --format '{{.Names}}  {{.State}}  {{.Status}}'

If access is denied, report the check as unavailable. Ask the host administrator to run the observation. Do not change socket permissions. A rootless deployment may use a different socket, and your default Docker context may point to another machine.

## Interpret the result

- **backup • exited • Exited (0)** can be a successful scheduled job. Check its expected finish time and the output artifact. The exit code alone cannot prove a usable backup.
- **api • restarting • Restarting (1)** suggests a repeating failure. Record two observations a minute apart and compare deployment timestamps.
- **worker • running • Up 3 hours (unhealthy)** means the process is running while its configured health check fails. A running container without a health check carries less evidence.
- **No rows** can mean a valid, empty daemon. Confirm you reached the intended socket before declaring every service down.

## Decide what to report

The preview flags paused, restarting, dead or unhealthy containers and nonzero exits. Zero running containers also deserves review, even if every stopped job exited cleanly. Confirm the expected services with the owner.

For a client update, include the host alias, expected role, observed state and next check. Omit raw logs, environment variables and image registry credentials. [Compare a repeat alert with a recovery](02-checks.md) or continue to the [Nginx worker check](12-nginx.md).
