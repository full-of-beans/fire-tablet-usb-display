#!/usr/bin/env python3
"""Device and network fixtures for the lifecycle tests."""
import os
from pathlib import Path
import signal
import sys
import time

root = Path(os.environ["FIRE_TEST_DIR"])
command = Path(sys.argv[0]).name
args = sys.argv[1:]
system_if, driver_if = "feth37", "feth42"


def read(name, default=""):
    try:
        return (root / name).read_text().strip()
    except FileNotFoundError:
        return default


def write(name, value):
    (root / name).write_text(str(value))


def remove(*names):
    for name in names:
        (root / name).unlink(missing_ok=True)


def record(event):
    with (root / "events").open("a") as log:
        print(event, file=log)


def adb():
    devices = read("devices", "TESTUSB device")
    if args == ["devices"]:
        if read("fault") == "adb-hang":
            time.sleep(60)
        print("List of devices attached")
        print(devices)
        return
    if args == ["-d", "get-serialno"] and devices == "TESTUSB device" and not read("remote"):
        print("TESTUSB")
        return
    if args[:3] != ["-s", "TESTUSB", "shell"] or "TESTUSB device" not in devices.splitlines():
        sys.exit(1)
    shell = args[3:]
    mode = read("mode", "adb")
    if shell == ["getprop sys.usb.config; getprop sys.usb.state"]:
        print(f"{mode}\n{read('usb_state', mode)}")
    elif shell[:3] == ["svc", "usb", "setFunctions"]:
        record(f"usb {shell[3]}")
        write("mode", "rndis,adb" if shell[3] == "rndis" else "adb")
        # The transport may disappear before ADB returns success.
        sys.exit(1)
    elif shell == ["ip", "-o", "link", "show"]:
        print("1: lo: <LOOPBACK,UP>")
        if mode == "rndis,adb":
            print("2: rndis0: <UP>")
    elif shell == ["ip", "-4", "-o", "addr", "show", "dev", "rndis0"] and mode == "rndis,adb":
        print(f"2: rndis0 inet {read('tablet_ip', '192.168.42.129/24')} scope global rndis0")
    elif shell == ["ping", "-c", "1", "-W", "2", "192.168.42.2"]:
        sys.exit(0 if read("configured") and read("fault") != "tablet-ping" else 1)
    else:
        sys.exit(1)


def tetherkit():
    record("bridge start")
    assert args == ["--vid", "1949", "--pid", "2005", "--lang", "en", "--no-color", "--stats", "0"]
    if read("fault") == "launch":
        sys.exit(1)

    def finish(received, _frame):
        record("bridge SIGINT" if received == signal.SIGINT else "bridge interrupted")
        remove("bridge_pid", "pair", "configured")
        sys.exit(0)

    signal.signal(signal.SIGINT, finish)
    signal.signal(signal.SIGTERM, finish)
    write("bridge_pid", os.getpid())
    if read("fault") != "timeout":
        write("pair", "yes")
        print(f"virtual interface pair ready: system side {system_if} <-> driver side {driver_if} (MTU 1500)", flush=True)
        print(f"==== interface ready: {system_if} ====", flush=True)
    while True:
        time.sleep(0.1)


def ifconfig():
    pairs_exist = read("pair")
    if args == ["-l"]:
        names = ["lo0", "en0", "feth0", "feth1"]
        if pairs_exist:
            names.extend([system_if, driver_if])
        print(" ".join(names))
    elif args == ["-a"]:
        print("en0: flags=8863<UP>")
        print(f"\tinet {read('interface_ip', '203.0.113.15 netmask 0xffffff00')}")
    elif len(args) == 1 and args[0] in [system_if, driver_if] and pairs_exist:
        local = args[0]
        peer = driver_if if local == system_if else system_if
        print(f"{local}: flags=8863<UP>")
        print(f"\tpeer: {'feth1' if read('fault') == 'bad-pair' else peer}")
        if local == system_if and read("configured"):
            print("\tinet 192.168.42.2 netmask 0xffffff00 broadcast 192.168.42.255")
    elif args == [system_if, "inet", "192.168.42.2", "netmask", "255.255.255.0", "up"]:
        record(f"configure {system_if}")
        if read("fault") == "ifconfig":
            sys.exit(1)
        write("configured", "yes")
    else:
        sys.exit(1)


def gateway():
    if read("fault") == "default-change" and read("configured"):
        return "203.0.113.254"
    return "203.0.113.1"


if command == "adb":
    adb()
elif command == "tetherkit-cli":
    tetherkit()
elif command == "ifconfig":
    ifconfig()
elif command == "sudo":
    if args == ["-v"]:
        if read("fault") == "sudo":
            sys.exit(1)
        while read("pause_sudo"):
            write("in_sudo", "yes")
            time.sleep(0.05)
    else:
        assert args[0] == "-n"
        os.execvp(args[1], args[1:])
elif command == "pgrep":
    assert args[0] == "-x"
    sys.exit(0 if args[1] == "tetherkit-cli" and (read("bridge_pid") or read("unmanaged")) else 1)
elif command == "netstat":
    assert args == ["-rn", "-f", "inet"]
    print("Routing tables\n\nInternet:\nDestination Gateway Flags Netif Expire")
    if not read("no_default"):
        print(f"default {gateway()} UGScg en0")
    print("127 127.0.0.1 UCS lo0")
    print(read("extra_route"))
    if read("configured"):
        print(f"192.168.42 link#22 UC {system_if}")
elif command == "route":
    assert args[:3] == ["-n", "get", "-inet"]
    if args[-1] == "default":
        assert not read("no_default")
        print(f"gateway: {gateway()}\ninterface: en0")
    elif args[-1] == "192.168.42.129":
        print(f"interface: {system_if if read('configured') else 'en0'}")
    else:
        sys.exit(1)
elif command == "ping":
    assert args == ["-n", "-c", "1", "-W", "1000", "-S", "192.168.42.2", "192.168.42.129"]
    sys.exit(0 if read("configured") and read("fault") != "mac-ping" else 1)
elif command == "lsof":
    assert args == ["-nP", "-a", "-i4TCP:28252", "-FnT"]
    if read("sockets"):
        print("p199\nf11\nn*:28252\nTST=LISTEN")
        print("f12\nn192.168.42.2:28252->192.168.42.129:57700\nTST=ESTABLISHED")
else:
    raise AssertionError(command)
