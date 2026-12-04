# Fire tablet USB display

Use an Amazon Fire HD 10 as a wired extended display for macOS with ADB, USB RNDIS, [TetherKit](https://github.com/XiaoMiku01/TetherKit) and [spacedesk](https://www.spacedesk.net/). The manual startup, extended display, interruption recovery and shutdown were tested on physical hardware. The automation has mocked tests and awaits physical acceptance.

## Quick start

1. Install the spacedesk macOS driver and Android viewer. Install ADB and TetherKit CLI if needed.

   ```sh
   brew install --cask android-platform-tools
   brew install XiaoMiku01/tap/tetherkit-cli
   ```

2. Enable USB debugging, plug the tablet in with a data cable, and authorize the Mac on the tablet. Start in ADB-only mode with just one device visible to ADB.
3. From the repository root as your normal user, run:

   ```sh
   ./scripts/start.sh
   ./scripts/status.sh
   ```

4. On the tablet, turn Wi-Fi off, manually connect the spacedesk viewer to `192.168.42.2`, and select extended desktop. Start the spacedesk server separately if needed.
5. Disconnect the viewer, then run `./scripts/stop.sh`. If tethering is interrupted, run `./scripts/start.sh` again. If the tablet is unplugged, reconnect and authorize it before retrying.

Startup prompts through ordinary `sudo` for TetherKit and the static IPv4 assignment. Start the scripts as your normal user. Obtain authorization on managed computers before installing drivers or invoking privileged commands. ADB, macOS networking utilities, Bash 3.2-compatible shell scripts and the system Perl runtime are used. See [compatibility](docs/compatibility.md) for versions and limitations, [architecture](docs/architecture.md) for the network and measurements, and [troubleshooting](docs/troubleshooting.md) for recovery.

## Manual fallback

If automation leaves a session pending, first use the [recovery procedure](docs/troubleshooting.md). Start the fallback with the tablet in ADB-only mode and any managed or manual TetherKit session stopped. Review `netstat -rn -f inet` and `ifconfig -a` for any network overlapping `192.168.42.0/24`, including VPN routes. Save the IPv4 default route locally for comparison.

```sh
route -n get -inet default
adb devices
adb shell svc usb setFunctions rndis
adb wait-for-device
adb shell getprop sys.usb.config
adb shell getprop sys.usb.state
adb shell ip -4 addr show rndis0
sudo tetherkit-cli --vid 1949 --pid 2005 --lang en --no-color --stats 0
```

Both USB properties should read `rndis,adb` and `rndis0` should have `192.168.42.129/24`. Keep TetherKit running in that terminal. In a second terminal, set `iface` to the **system-facing** name printed by TetherKit and confirm `ifconfig` shows the driver-facing interface as its peer. The following example uses `feth0`.

```sh
iface=feth0
ifconfig "$iface"
sudo ifconfig "$iface" inet 192.168.42.2 netmask 255.255.255.0 up
route -n get 192.168.42.129
route -n get -inet default
ping -c 3 192.168.42.129
adb shell ping -c 3 192.168.42.2
```

The tablet route should use the new interface, and the default route should match the original. Use the static IP above and leave DHCP and TetherKit's suggested default gateway steps unused. Connect the viewer as in the quick start.

To shut down, disconnect the viewer, press Ctrl+C in TetherKit's terminal, and verify the virtual pair and its routes disappear. Then restore ADB-only mode:

```sh
adb shell svc usb setFunctions none
adb wait-for-device
adb shell getprop sys.usb.config
adb shell getprop sys.usb.state
adb shell ip -o link show
tetherkit-cli --list
```

Expect `adb` for both properties, no `rndis0` interface and no RNDIS device in TetherKit's list. The physical test needed no cable reconnect.

## Hardware acceptance checklist

- [ ] With the tablet authorized and both USB properties at `adb`, capture the Mac's default route locally and run `./scripts/start.sh` twice. Confirm a single virtual pair, matching default route, and successful bidirectional checks in `./scripts/status.sh`.
- [ ] Turn tablet Wi-Fi off, connect to `192.168.42.2`, extend the desktop, move a window onto it, and check for the TCP listener and USB connection in status.
- [ ] Toggle USB tethering to interrupt the session. Run status and start again, reconnect the viewer if needed, and confirm the display works.
- [ ] Disconnect the viewer, run stop twice, and check that ADB is available, both USB properties read `adb`, `rndis0` and both session interfaces and their routes have disappeared, and the default route is preserved.
- [ ] Start again, unplug the tablet, and run stop. Confirm bounded shutdown and a message deferring USB restoration. Reconnect and authorize the same tablet, run start, reconnect the viewer, and finish with stop.
