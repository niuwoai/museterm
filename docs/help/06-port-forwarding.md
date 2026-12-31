---
title: "SSH local port forwarding on macOS with MuseTerm"
nav: "Local port forwarding"
order: 1.2
description: "Open a remote web app on your Mac with an SSH local forward. See which port belongs to each machine and how to diagnose a refused connection."
---

Suppose a development dashboard listens on the Linux server at `127.0.0.1:3000`. You can reach it in your Mac browser through an SSH connection you are authorized to use. The service can keep listening on the server’s loopback interface.

## Choose two different ports

Use **8080** on the Mac and **3000** on the server for this example. Choosing different numbers makes it easier to see which end needs attention when something fails.

1. [Verify the SSH profile](05-ssh-config.md) and confirm that local forwarding is permitted. Use a development host for the first test.
2. Edit that profile in MuseTerm. Under **Port forwards**, add this single line in the profile editor.

       local|8080|127.0.0.1:3000

3. Save the profile and connect in a new SSH tab. Check that the listener is bound only to loopback before using it. Keep the connection open.
4. For a plain HTTP service, visit `http://127.0.0.1:8080` on your Mac. You can also use **Access port forwards** on the connected profile. Verify that you see the expected dashboard.

The first number is the listening port on the Mac. The destination after the second separator is interpreted from the SSH server. Even when a jump host carries the connection, the final SSH server needs to reach that destination. See [LocalForward in OpenSSH](https://man.openbsd.org/ssh_config.5#LocalForward).

## Diagnose a failed test

- **Address already in use** means another listener may own 8080. Choose a free Mac port, such as 8081, and update the browser URL. Leave 3000 unchanged.
- **Connection refused after SSH connected** can mean the dashboard stopped or is listening on a different server address. Check the service on its own host first.
- **An unexpected page** can indicate an old tunnel or a local development server. Check the profile and port before entering credentials.
- **Forwarding prohibited** requires a policy decision by the server administrator. Stop and check the approved access method.

## Close the tunnel

Close the SSH connection used for the test. Check that the local URL no longer opens a fresh connection. If you only needed the forward once, remove its line from the profile before reconnecting. Scheduled [Ops health checks](02-checks.md) skip profile port forwards.
