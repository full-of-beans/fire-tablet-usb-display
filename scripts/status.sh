#!/usr/bin/env bash
adb get-state
adb shell getprop sys.usb.state
adb shell ip addr show rndis0
tetherkit-cli --list
route -n get 192.168.42.129
ping -c 3 192.168.42.129
lsof -nP -iTCP:28252
