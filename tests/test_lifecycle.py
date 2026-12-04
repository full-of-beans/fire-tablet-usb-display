"""Run the public Bash entry points with a stateful mock of macOS and ADB."""
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time
import unittest

REPO = Path(__file__).resolve().parents[1]


class Lifecycle(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="fire display ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.state = self.root / ".fire-tablet-usb-display"
        self.session = self.state / "session"
        self.bin = self.root / "bin"
        self.bin.mkdir()
        for name in ("adb", "ifconfig", "lsof", "netstat", "pgrep", "ping", "route", "sudo", "tetherkit-cli"):
            (self.bin / name).symlink_to(REPO / "tests/mock.py")
        self.env = {**os.environ, "HOME": str(self.root), "FIRE_TEST_DIR": str(self.root),
                    "PATH": str(self.bin) + os.pathsep + os.environ["PATH"]}
        self.addCleanup(self.cleanup_bridge)

    def cleanup_bridge(self):
        self.remove("pause_sudo", "fault", "devices", "unmanaged")
        if self.session.exists():
            self.invoke("stop", check=False)
        if self.read("bridge_pid"):
            self.interrupt_bridge()

    def write(self, name, value):
        (self.root / name).write_text(value)

    def read(self, name):
        path = self.root / name
        return path.read_text().strip() if path.exists() else ""

    def remove(self, *names):
        for name in names:
            (self.root / name).unlink(missing_ok=True)

    def interrupt_bridge(self):
        os.kill(int(self.read("bridge_pid")), signal.SIGTERM)
        self.wait_until(lambda: not self.read("bridge_pid"))

    def wait_until(self, predicate):
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            if predicate():
                return
            time.sleep(0.05)
        self.fail("Timed out waiting for test fixture")

    def command(self, action):
        return [str(REPO / "scripts" / (action + ".sh"))]

    def invoke(self, action, *, check=True):
        result = subprocess.run(self.command(action), env=self.env, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=45)
        self.assertEqual(result.returncode == 0, check, result.stdout)
        return result.stdout

    def assert_clean(self):
        self.assertFalse(self.session.exists())
        self.assertFalse(self.read("pair"))
        self.assertFalse(self.read("configured"))
        self.assertFalse(self.read("bridge_pid"))
        self.assertIn(self.read("mode"), ("", "adb"))

    def test_start_status_stop_and_repetition(self):
        self.assertIn("feth37", self.invoke("start"))
        self.assertIn("Already running", self.invoke("start"))
        self.assertEqual(self.read("events").count("bridge start"), 1)
        self.assertIn("configure feth37", self.read("events"))
        self.write("sockets", "yes")
        status = self.invoke("status")
        for text in ("USB state: rndis,adb", "192.168.42.129/24", "feth37 (192.168.42.2)",
                     "tablet: reachable", "Mac: reachable", "listener: visible", "connection: established"):
            self.assertIn(text, status)
        self.assertEqual(self.state.stat().st_mode & 0o777, 0o700)
        self.assertIn("configuration and state are adb", self.invoke("stop"))
        self.assertIn("No managed session", self.invoke("stop"))
        self.assertEqual(self.read("events").splitlines(),
                         ["usb rndis", "bridge start", "configure feth37", "bridge SIGINT", "usb none"])
        self.assertEqual((self.state / "last.log").stat().st_mode & 0o777, 0o600)
        self.assert_clean()

    def test_status_is_read_only_without_session(self):
        self.write("devices", "")
        self.assertIn("ADB tablet: missing", self.invoke("status"))
        self.assertFalse(self.state.exists())
        self.assertFalse(self.read("events"))

    def test_concurrent_operation(self):
        self.write("pause_sudo", "yes")
        with subprocess.Popen(self.command("start"), env=self.env, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as first:
            try:
                self.wait_until(lambda: self.read("in_sudo"))
                for action in ("start", "stop"):
                    self.assertIn("Another session operation", self.invoke(action, check=False))
            finally:
                self.remove("pause_sudo")
            output, _ = first.communicate(timeout=25)
            self.assertEqual(first.returncode, 0, output)
        self.invoke("stop")
        self.assert_clean()

    def test_device_preflight(self):
        for devices, expected in (("", "missing"), ("TESTUSB unauthorized", "unauthorized"),
                                  ("TESTUSB device\nOTHER offline", "multiple")):
            with self.subTest(devices=devices):
                self.write("devices", devices)
                self.assertIn(expected, self.invoke("start", check=False))
                self.assertFalse(self.read("events"))
        self.remove("devices")
        self.write("remote", "yes")
        self.assertIn("no authorized USB transport", self.invoke("start", check=False))
        self.assert_clean()

    def test_unresponsive_adb_is_bounded(self):
        self.write("fault", "adb-hang")
        deadline = time.monotonic() + 12
        self.assertIn("ADB tablet: unavailable", self.invoke("start", check=False))
        self.assertLess(time.monotonic(), deadline)
        self.assertFalse(self.read("events"))

    def test_unsupported_usb_mode(self):
        self.write("usb_state", "mtp,adb")
        self.assertIn("Expected ADB-only", self.invoke("start", check=False))
        self.assert_clean()
        self.assertFalse(self.read("events"))

    def test_subnet_overlap_and_unrelated_routes(self):
        for fixture in ("192.168.42 link#9 UC en9", "192.168.42.129 link#9 UHS en9",
                        "192.168/16 link#9 US utun9", "128.0/1 link#9 US utun9"):
            with self.subTest(fixture=fixture):
                self.write("extra_route", fixture)
                self.assertIn("overlaps", self.invoke("start", check=False))
                self.assertFalse(self.read("events"))
        unrelated = "10.0/8 link#9 US utun9"
        self.write("extra_route", unrelated)
        self.write("interface_ip", "192.168.40.7 netmask 0xfffffc00")
        self.assertIn("overlaps", self.invoke("start", check=False))
        self.remove("interface_ip")
        self.invoke("start")
        self.invoke("stop")
        self.assertEqual(self.read("extra_route"), unrelated)
        self.assert_clean()

    def test_no_default_route(self):
        self.write("no_default", "yes")
        self.invoke("start")
        self.invoke("stop")
        self.assert_clean()

    def test_wrong_ip(self):
        self.write("tablet_ip", "192.168.42.129/25")
        self.assertIn("Expected exactly", self.invoke("start", check=False))
        self.assertEqual(self.read("events").splitlines(), ["usb rndis", "usb none"])
        self.assert_clean()

    def test_rollback_after_bridge_failures(self):
        failures = {
            "launch": "verified interface pair", "timeout": "verified interface pair",
            "bad-pair": "verified interface pair", "ifconfig": "Static IPv4 configuration failed",
            "mac-ping": "bidirectional connectivity", "tablet-ping": "bidirectional connectivity",
            "default-change": "default routing changed",
        }
        for fault, expected in failures.items():
            with self.subTest(fault=fault):
                self.remove("events")
                self.write("fault", fault)
                self.assertIn(expected, self.invoke("start", check=False))
                self.assert_clean()
                events = self.read("events").splitlines()
                self.assertEqual(events[0], "usb rndis")
                self.assertEqual(events[-1], "usb none")
                if fault != "launch":
                    self.assertIn("bridge SIGINT", events)
                if fault in ("timeout", "bad-pair"):
                    self.assertFalse(any(line.startswith("configure") for line in events))

    def test_privilege_denied_or_unmanaged_bridge(self):
        self.write("fault", "sudo")
        self.assertIn("Administrator authorization", self.invoke("start", check=False))
        self.remove("fault")
        self.write("unmanaged", "yes")
        self.assertIn("unmanaged TetherKit", self.invoke("start", check=False))
        self.assertFalse(self.read("events"))
        self.assert_clean()

    def test_stale_tracking_leaves_unrelated_pid_alive(self):
        self.state.mkdir(mode=0o700)
        self.session.mkdir(mode=0o700)
        self.write("mode", "rndis,adb")
        (self.session / "tablet").write_text("TESTUSB\nadb\n")
        with subprocess.Popen(["sleep", "60"]) as other:
            try:
                fake_start = subprocess.check_output(["ps", "-p", str(other.pid), "-o", "lstart="], text=True)
                (self.session / "bridge").write_text(f"{other.pid}\n{self.session}/log.ABC123\n{fake_start}")
                self.assertIn("stopped or stale", self.invoke("status"))
                self.invoke("stop")
                self.assertIsNone(other.poll())
            finally:
                other.terminate()
        self.assert_clean()

    def test_interruption_and_repeat_start_recovers(self):
        self.invoke("start")
        self.interrupt_bridge()
        self.assertIn("stopped or stale", self.invoke("status"))
        self.assertEqual(self.read("mode"), "rndis,adb")
        self.assertIn("USB display link ready", self.invoke("start"))
        self.assertEqual(self.read("events").count("bridge start"), 2)
        self.invoke("stop")
        self.assert_clean()

    def test_disconnection_defers_restoration_and_reconnect_recovers(self):
        self.invoke("start")
        self.write("devices", "")
        output = self.invoke("stop", check=False)
        self.assertIn("Reconnect and authorize", output)
        self.assertFalse(self.read("bridge_pid"))
        self.assertTrue(self.session.exists())
        self.assertNotIn("usb none", self.read("events"))
        self.write("devices", "OTHER device")
        self.invoke("stop", check=False)
        self.assertNotIn("usb none", self.read("events"))
        self.remove("devices")
        self.invoke("start")
        self.invoke("stop")
        self.assert_clean()


if __name__ == "__main__":
    unittest.main(verbosity=2)
