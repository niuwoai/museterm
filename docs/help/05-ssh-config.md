---
title: "Import SSH config and check jump hosts on Mac"
nav: "SSH config and jump hosts"
order: 1.1
description: "Move named hosts from ~/.ssh/config into MuseTerm, verify the destination and jump host, and troubleshoot missing SSH profiles."
---

If you can already type `ssh staging` on your Mac, start with the same alias in MuseTerm. You can check the route before opening a remote shell. This walkthrough uses the English labels in MuseTerm 1.297.0.

## Find the host you expect to import

Open your existing `~/.ssh/config` in a local editor. In this illustrative entry, **staging** is the shortcut and **app.example.com** is the destination. Leave your actual configuration in place.

    Host staging
        HostName app.example.com
        User deploy
        Port 2222

Choose **SSH Hosts → Import** in MuseTerm. Look for the named host and open its profile. A pattern such as `Host *` can set defaults for many connections. It does not supply a concrete server to add to the list.

## Compare the effective route

On the Mac, run `ssh -G staging` with your own alias in a trusted configuration. This prints the settings OpenSSH would use. Compare the following values with the profile and **Effective OpenSSH config** in MuseTerm.

- **hostname** should be the actual server. An alias and a DNS name can differ.
- **user** and **port** belong to that server. In this example, expect `deploy` and `2222`.
- **identityfile** points to a key on your Mac. Confirm the intended file is available without copying its contents.
- **proxyjump**, when present, identifies the intermediate host or chain. Check **Jump hosts** in the order you traverse them from the Mac.

For example, if you reach staging through a gateway, a successful login to the gateway proves only the first hop. Compare the gateway user and key separately from the destination user and key. Avoid posting the full configuration in a support ticket.

## Check where a connection stops

If Import finds nothing, confirm that the file belongs to your current Mac user and contains explicit host names. If the destination looks wrong, review included files and default rules in the [OpenSSH configuration reference](https://man.openbsd.org/ssh_config.5). Resolve differences before connecting.

Verify host fingerprints with your administrator, then check the final server with `hostname`. See [first connection troubleshooting](01-start.md) for changed keys or rejected logins. Once the route works, you can [forward a service through the SSH profile](06-port-forwarding.md).
