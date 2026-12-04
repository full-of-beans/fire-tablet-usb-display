#!/usr/bin/env bash
set -euo pipefail
iface=${1:?Usage: bash scripts/configure.sh fethN}
[[ "$iface" =~ ^feth[0-9]+$ ]] || exit 1
ifconfig "$iface"
netstat -rn -f inet
read -r -p 'Verified TetherKit interface and no subnet overlap? [y/N] ' answer
[[ "$answer" == y ]] || exit 1
sudo ifconfig "$iface" inet 192.168.42.2 netmask 255.255.255.0 up
route -n get 192.168.42.129
ping -c 3 192.168.42.129
