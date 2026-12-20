#!/usr/bin/env python3
"""Exercise the actual QMP shutdown verifier with an in-memory monitor."""
import io
import json
import unittest
from unittest.mock import patch
from minix_qemu_poweroff import verify_poweroff


class Console:
    sent = None

    def recv(self, size):
        return b"powering off"

    def sendall(self, value):
        self.sent = value


class Monitor:
    def __init__(self, event):
        lines = [{"QMP": {"version": {}}}, {"return": {}}, event]
        self.input = io.BytesIO(b"".join(json.dumps(line).encode() + b"\n" for line in lines))
        self.output = []

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        pass

    def settimeout(self, _):
        pass

    def connect(self, _):
        pass

    def makefile(self, *args, **kwargs):
        return self

    def readline(self):
        return self.input.readline()

    def write(self, data):
        self.output.append(data)


class Poweroff(unittest.TestCase):
    def run_event(self, message):
        monitor = Monitor(message)
        console = Console()
        log = io.BytesIO()
        with patch("minix_qemu_poweroff.socket.socket", return_value=monitor), \
                patch("minix_qemu_poweroff.select.select", side_effect=[
                    ([console], [], []), ([monitor], [], [])]):
            verify_poweroff("dummy.sock", console, timeout=2, serial=log)
        self.assertEqual(log.getvalue(), b"powering off")
        self.assertEqual(console.sent, b"/sbin/halt -p\r")
        self.assertEqual(json.loads(monitor.output[0])["execute"], "qmp_capabilities")

    def test_guest_shutdown(self):
        self.run_event({"event": "SHUTDOWN", "data": {"reason": "guest-shutdown"}})

    def test_wrong_shutdown(self):
        with self.assertRaises(RuntimeError):
            self.run_event({"event": "SHUTDOWN", "data": {"reason": "host-qmp-quit"}})

    def test_timeout(self):
        with patch("minix_qemu_poweroff.socket.socket", return_value=Monitor({})), \
                patch("minix_qemu_poweroff.select.select", return_value=([], [], [])):
            with self.assertRaisesRegex(RuntimeError, "timed out"):
                verify_poweroff("dummy.sock", Console(), timeout=2)

    def test_reset(self):
        with self.assertRaises(RuntimeError):
            self.run_event({"event": "RESET"})


if __name__ == "__main__":
    unittest.main()
