# Fire tablet USB display

Use an Amazon Fire tablet as a wired extended display for macOS using ADB, RNDIS, [TetherKit](https://github.com/XiaoMiku01/TetherKit), and [spacedesk](https://www.spacedesk.net/).

Verified on Fire HD 10 (Android 9/API 28) and Apple Silicon macOS 26.5.2, with tablet Wi-Fi disabled. Exact application versions and tablet generation are pending. No root on Android, kernel extensions or SIP changes required. Obtain authorization before installing software or running privileged commands on managed computers.

## Setup

Install the spacedesk macOS driver and Android viewer, enable USB debugging and authorize the Mac.

```sh
brew install android-platform-tools
brew install XiaoMiku01/tap/tetherkit-cli
adb devices
adb shell svc usb setFunctions rndis
adb shell ip addr show rndis0
tetherkit-cli --list
sudo tetherkit-cli --vid 1949 --pid 2005
```

Leave the bridge running. Identify its system-facing virtual Ethernet interface from the output. In a second terminal, assuming feth0 and tablet IP 192.168.42.129/24 (verify both and check for subnet overlap):

```sh
sudo ifconfig feth0 inet 192.168.42.2 netmask 255.255.255.0 up
route -n get 192.168.42.129
ping -c 3 192.168.42.129
adb shell ping -c 3 192.168.42.2
```

Manually add 192.168.42.2 in the viewer, connect, select extended desktop and disable tablet Wi-Fi to confirm USB operation. Stop TetherKit with Ctrl+C; unplug the tablet to reset USB mode. Re-enable RNDIS after reconnecting.

See [architecture](docs/architecture.md), [troubleshooting](docs/troubleshooting.md), [compatibility](docs/compatibility.md) and [experimental scripts](scripts/). Scripts are not hardware-tested; invoke with bash.
