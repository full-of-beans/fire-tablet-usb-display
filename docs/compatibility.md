# Compatibility

The manual procedure was verified on a physical wired extended desktop with tablet Wi-Fi disabled.

| Component | Verified baseline |
| --- | --- |
| Tablet | Amazon Fire HD 10 (2019, ninth generation), KFMAWI |
| Device codename | maverick |
| Android | 9 / API 28 |
| Incremental build | 0031575863172 |
| macOS | 26.5.2 (25F84), Apple Silicon |
| ADB | 1.0.41, platform tools 37.0.3-16887417 |
| USB RNDIS VID:PID | `1949:2005` |
| TetherKit CLI | 0.1.5, from the `XiaoMiku01/tap/tetherkit-cli` Homebrew formula |
| spacedesk Android viewer | 2.1.40, version code 181, package `ph.spacedesk.beta` |
| spacedesk macOS driver | Exact version pending |

TetherKit CLI 0.1.5 lists macOS 13.3 as its minimum. The complete setup was tested on the macOS version shown above. The Fire OS marketing version is pending.

The scripts target a single directly attached, authorized ADB transport starting in `adb` mode. They expect the verified RNDIS address, subnet, VID/PID and TetherKit 0.1.5 log and interface formats. They use macOS networking commands, Bash 3.2-compatible syntax and the system Perl runtime for the advisory lock, subprocess timeouts and bridge supervision.

The full manual lifecycle has been hardware-tested. The script lifecycle has been exercised with mocks and awaits the [hardware acceptance checks](../README.md#hardware-acceptance-checklist). Recovery is explicit. Automatic TetherKit reconnection remains unverified, and spacedesk launch and viewer connection remain manual.

ADB runs as the current user. TetherKit and the one static `ifconfig` invocation use ordinary macOS administrator privileges. The design expects sudo to supervise and relay signals to TetherKit. A managed Mac may restrict USB debugging, driver installation, BPF, virtual Ethernet, ICMP, or the sudo commands. Local `lsof` visibility can also vary by account or process ownership.
