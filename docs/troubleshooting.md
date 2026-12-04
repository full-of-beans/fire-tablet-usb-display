# Troubleshooting

## Start with status

Run `./scripts/status.sh` to inspect ADB authorization, USB mode, the bridge, the route, bidirectional connectivity, and TCP port 28252. A listener on the USB address or wildcard can accept a connection. The established-connection test looks for both USB endpoints and allows any tablet source port. Depending on local permissions, `lsof` may not show the server's sockets.

- **ADB missing, unauthorized or multiple.** Use a data cable, unlock and authorize the tablet, and disconnect other ADB devices. Start expects both USB properties to show `adb` and `rndis0` to be absent. For a leftover manual RNDIS session, finish the [manual shutdown](../README.md#manual-fallback) first.
- **Subnet conflict.** Inspect `netstat -rn -f inet` and `ifconfig -a` locally. A VPN supernet, split default, or host route can overlap the USB subnet. The same applies to another interface on an overlapping subnet. Use an approved environment where that subnet is available.
- **Bridge fails to start.** Check the active log under `~/.fire-tablet-usb-display/session/` or `~/.fire-tablet-usb-display/last.log` after cleanup. Close any manual TetherKit CLI or GUI session before retrying. Confirm the environment allows the privileged commands. TetherKit `--list` can identify USB RNDIS `1949:2005` while RNDIS is enabled.
- **USB link up, viewer unavailable.** Check that the spacedesk server has started, that the viewer uses `192.168.42.2`, and that tablet Wi-Fi is off. Check the Mac display arrangement and choose extended desktop. Keep firewall, DNS, VPN, SIP and routing policies in place.

## Recover from an interruption

During the physical test, toggling USB tethering removed both Mac virtual interfaces and broke ping. Both tablet USB properties stayed at `rndis,adb`, and `rndis0` stayed up with `192.168.42.129/24`. Restarting TetherKit and reapplying the static Mac IP restored the display without unplugging the tablet.

With automation, run `./scripts/start.sh` to recover an unhealthy managed session and start again. For an explicit restart, disconnect the viewer and run `./scripts/stop.sh` followed by `./scripts/start.sh`. Reconnect the viewer if needed. After a physical unplug, stop can clean up the local bridge but returns an error if it cannot verify USB restoration. Reconnect and authorize the original tablet, then retry stop or start.

If stop reports persistent processes or interfaces, inspect the private log and status. An interrupted supervisor can leave a TetherKit process outside automation's ownership. Close a known manual session from its original terminal, or have the host administrator identify and stop a leftover process gracefully, then retry stop. The normal shutdown path leaves interface and route removal to TetherKit and macOS. If the network changed during setup, startup reports the change and rolls back its session.

Session files and logs are readable by the invoking user. Redact device serials, MAC addresses, usernames, hostnames and unrelated addresses before sharing diagnostic output.

## Earlier USB experiments

The Android tethering settings intent failed and `dumpsys tethering` was unavailable. The connectivity dump showed an RNDIS tetherable interface pattern. The USB service offered RNDIS, while ECM and NCM were unavailable. macOS saw the USB device without attaching a usable native RNDIS interface. TetherKit identified the RNDIS device with control interface 0, data interface 1, and signature `e0/01/03`.

The earlier `adb reverse tcp:28252 tcp:28252` experiment established a Mac loopback connection from tablet `toybox nc`. The viewer's manual localhost connection spun indefinitely, with no matching loopback TCP packets observed. Localhost rejection or discovery requirements remain hypotheses.
