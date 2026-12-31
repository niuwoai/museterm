---
title: "Nginx health checks: workers, config and HTTP"
nav: "Nginx worker checks"
order: 2.3
description: "Check a Linux Nginx service over SSH and distinguish a running worker, a valid on-disk configuration and a working upstream route."
---

A client reports a 502. The server dashboard shows a running Nginx process. Both observations can be correct. Test each layer separately and record which machine answered.

## 1. Identify the process

In an authorized SSH session, confirm the target and list Nginx processes.

    hostname
    ps -C nginx -o pid,stat,args

A master process and one or more live worker processes are typical. The Ops preview looks specifically for workers. A stopped or zombie process cannot serve requests. If Nginx runs inside a container, confirm where you can see its processes and [check the container state](11-docker.md). A different proxy can also be listening on the port.

## 2. Test the intended configuration

If you administer this installation and have permission to read its configuration and referenced files, use the [Nginx configuration test](https://nginx.org/en/docs/switches.html).

    nginx -t

A permission error leaves the result unresolved. A successful test describes the files on disk. A running worker may still use an earlier configuration. Check the active executable and configuration path with the service owner before planning a change. This walkthrough does not reload the service.

## 3. Check the route a client uses

Replace the example URL with a documented, read-only health endpoint for your service. Test from the affected network. Keep normal TLS verification enabled.

    curl --silent --show-error --max-time 10 --output /dev/null --write-out '%{http_code}\n' https://app.example.com/health

A 502 can involve the upstream or another gateway. A 200 on a static health page says little about a failing API route. A TLS error occurs before an HTTP status can confirm application health. [Check the certificate](13-tls.md) and identify where TLS terminates.

Record the worker observation and the HTTP observation separately in your [client report](03-schedules.md). A useful update is “Workers were present at 09:10 UTC. The API health route still returned 502 from the client network.”
