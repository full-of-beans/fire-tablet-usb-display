#!/usr/bin/env bash
# Shared helpers; Bash 3.2 compatible.
set -euo pipefail
umask 077
state="$HOME/.fire-tablet-usb-display"
mkdir -p "$state"
die() { echo "$*" >&2; exit 1; }
lock() { mkdir "$state/lock" 2>/dev/null || die "Another operation or stale lock exists: $state/lock"; trap 'rmdir "$state/lock"' EXIT; }
device() {
  local serial
  serial=$(adb devices | awk 'NR>1 && NF>=2 {print $1}')
  [[ -n "$serial" && "$serial" != *$'\n'* ]] || die "Connect exactly one authorized ADB device."
  [[ $(adb -s "$serial" get-state) == device ]] || die "ADB device not authorized."
  SERIAL=$serial
}
ad() { adb -s "$SERIAL" "$@"; }
wait_mode() {
  local i
  for ((i=0;i<30;i++)); do
    if [[ $(ad shell getprop sys.usb.state 2>/dev/null | tr -d '\r') == "$1" ]]; then return 0; fi
    sleep 1
  done
  return 1
}
owned() {
  [[ -f "$state/pid" && -f "$state/identity" ]] || return 1
  PID=$(cat "$state/pid")
  [[ "$PID" =~ ^[0-9]+$ ]] || return 1
  [[ $(ps -p "$PID" -o lstart= -o command= 2>/dev/null) == "$(cat "$state/identity")" ]]
}
route_iface() { route -n get "$1" 2>/dev/null | awk '/interface:/ {print $2}'; }
