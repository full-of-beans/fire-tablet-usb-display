#!/usr/bin/env bash
set -euo pipefail
read -r -p 'Stopped TetherKit with Ctrl+C? [y/N] ' answer
[[ "$answer" == y ]] || exit 1
adb get-state | grep -qx device
adb shell svc usb setFunctions none
