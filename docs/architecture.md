# Architecture

The spacedesk server sends display data over TCP port 28252 and macOS IPv4. A virtual Ethernet pair created by TetherKit carries traffic into its userspace RNDIS bridge. The bridge sends the frames over USB to the tablet's `rndis0` interface and the spacedesk viewer. ADB remains available on the same USB cable for discovery, USB mode changes and diagnostics.

| Endpoint | IPv4 |
| --- | --- |
| Mac, system-facing TetherKit interface | `192.168.42.2/24` |
| Tablet, `rndis0` | `192.168.42.129/24` |

Startup checks the IPv4 route table and on-link interface subnets for overlap. It checks again before assigning the static address and compares the IPv4 default routes and selected default after configuration. On the supported baseline, enabling RNDIS changes both USB properties from `adb` to `rndis,adb`. Before the bridge attaches, `rndis0` can show `NO-CARRIER`.

The private session directory records the tablet and its original mode before switching USB functions. It journals the supervisor and new interface pair as startup progresses. A kernel advisory lock serializes start and stop for the current account and releases when the operations exit. Status reads session state and probes connectivity without changing network or USB configuration. It can observe a transition while start or stop is running.

The same-user supervisor runs the authorized TetherKit command. It accepts a shutdown request tied to its session and sends SIGINT to its own sudo child. The PID, process start time, owner and unique log path identify the supervisor. The supervisor owns and reaps its child. TetherKit tears down its pair and macOS removes the associated routes. Once the pair is gone, the controller verifies ADB-only mode and the absence of `rndis0`. A disconnected tablet leaves a pending restoration record for that device.

## Manual measurements

The physical test observed an established connection from `192.168.42.2:28252` to `192.168.42.129:57700`. The viewer's source port is ephemeral.

| Mac-to-tablet traffic across 21 one-second samples | Bytes/s | Mbps |
| --- | ---: | ---: |
| Minimum | 5,076,805 | 40.61 |
| Mean | 6,879,756 | 55.04 |
| Maximum | 8,481,153 | 67.85 |

These samples describe traffic from an active display session. They do not measure maximum USB throughput. TetherKit reported USB High-Speed signaling at 480 Mbps and MTU 1500. Virtual Ethernet media speed and the nominal RNDIS link speed are also separate from the measured traffic.

The sampled interface reported no errors or collisions. Ping succeeded three times in each direction, averaging 1.083 ms from Mac to tablet and 0.326 ms from tablet to Mac. The manual shutdown removed the pair and its routes and preserved the original default route.
