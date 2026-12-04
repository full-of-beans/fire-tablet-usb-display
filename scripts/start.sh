#!/usr/bin/env bash
set -euo pipefail
command -v adb >/dev/null
command -v tetherkit-cli >/dev/null
adb get-state | grep -qx device
adb shell svc usb setFunctions rndis
adb wait-for-device
adb shell ip addr show rndis0
tetherkit-cli --list
echo 'Identify system-facing feth interface; run bash scripts/configure.sh fethN in another terminal.'
sudo tetherkit-cli --vid 1949 --pid 2005
