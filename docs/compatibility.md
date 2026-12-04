# Compatibility

Verified wired extended display operation on 2026-12-04 with tablet Wi-Fi disabled.

| Component | Baseline |
| --- | --- |
| Tablet model | KFMAWI (Fire HD 10, 2019 / 9th generation, inferred from model) |
| Device codename | maverick |
| Android | 9 / API 28 |
| Incremental build | 0031575863172 |
| macOS | 26.5.2 (25F84), arm64 |
| ADB | 1.0.41; platform tools 37.0.3-16887417 |
| RNDIS VID:PID | 1949:2005 |
| TetherKit CLI | 0.1.5 (Homebrew; reports macOS 13.3+ minimum) |
| spacedesk Android viewer | 2.1.40 (version code 181) |
| spacedesk macOS driver | Exact version pending |

The minimum macOS version reported by TetherKit is not a verified minimum for the complete display solution. Exact Fire OS marketing version remains pending. Other platforms, reconnect reliability, performance and scripts are not validated.

Version information was collected using sw_vers, uname -m, adb version, tetherkit-cli --version, brew list --versions tetherkit-cli, selected Android getprop queries and dumpsys package ph.spacedesk.beta. Do not publish device serials, usernames, hostnames or full device property dumps.
