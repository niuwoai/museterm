---
title: "Check SSL certificate expiry on Linux with OpenSSL"
nav: "TLS certificate expiry"
order: 2.4
description: "Read a PEM certificate over SSH, check its 30-day renewal window and investigate a difference between the file and the certificate clients see."
---

A renewed certificate can be present on disk while a browser still receives the previous one. Track two observations separately. Which certificate file did you inspect, and which endpoint did the client reach?

## Read a public leaf certificate

On an authorized server, replace the sample path with the configured public certificate file. Use a PEM file containing the leaf certificate first. Never use the private key or paste certificate material into an online tool.

    cert=/etc/ssl/certs/example-leaf.pem
    openssl x509 -in "$cert" -noout -subject -issuer -enddate

Check that the subject is the one you expected. If the file is missing or cannot be read, stop. Record the observation as incomplete. An unreadable file tells you nothing about its expiry.

## Check the next 30 days

Thirty 24-hour days equal 2,592,000 seconds. [OpenSSL x509](https://docs.openssl.org/3.0/man1/openssl-x509/) accepts that interval with `-checkend`.

    openssl x509 -in "$cert" -noout -checkend 2592000
    printf 'exit status %s\n' "$?"

For a valid, readable file, status zero means the certificate remains valid beyond that expiry window. A nonzero status warrants reading the diagnostic first. Parsing or permission errors can also return failure. The [Ops preview](08-linux-checklist.md) requests review with 30 days or less remaining.

## Compare the browser observation

Open your own HTTPS service in a browser and view the certificate details. Compare the expiry time in UTC and the issuer. If the browser shows a different certificate, identify whether a CDN, load balancer or [Nginx proxy](12-nginx.md) terminates TLS. Check the certificate at that layer before scheduling any restart.

Use the [renewal calculator](14-tools.md) with the expiry time alone to set a reminder. Expiry checks do not establish that the hostname matches, the chain is trusted or a renewal job will run.
