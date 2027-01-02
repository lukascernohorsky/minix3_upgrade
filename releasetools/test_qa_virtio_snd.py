#!/usr/bin/env python3
"""Independent ordinary silent PCM qualification fixture checks."""
import re
import subprocess
import socket
import tempfile
from pathlib import Path
import unittest
from qa_virtio_snd import guest_plan, qualification, qemu_options, RECEIPT


class SoundFixture(unittest.TestCase):
    nonce = "uefi1234abcd"

    def test_versions(self):
        for v in ("QEMU emulator version 8.2.2", "QEMU emulator version 9.1.0", "9.2.0"):
            with self.assertRaises(ValueError):
                qemu_options(v)
        for v in ("9.2.0", "10.0.2", "10.2.0"):
            opts = qemu_options("QEMU emulator version " + v)
            self.assertEqual(opts, ["-audiodev", "none,id=fixturesnd", "-device",
                                    "virtio-sound-pci,audiodev=fixturesnd,streams=2,disable-legacy=on,disable-modern=off"])

    def test_plan(self):
        p = guest_plan(self.nonce)
        self.assertEqual(len(p), 27)
        self.assertEqual(len({m for _, m, _ in p}), len(p))
        self.assertTrue(all(c.endswith(" && echo " + m) and len(c.encode("ascii")) <= 240
                            for c, m, _ in p))
        self.assertEqual(sum("minix-service up" in c for c, _, _ in p), 2)
        self.assertEqual(sum("minix-service down" in c for c, _, _ in p), 2)
        self.assertEqual(sum("cmp " in c for c, _, _ in p), 6)
        self.assertEqual(sum("bs=3840 count=2" in c for c, _, _ in p), 5)
        self.assertEqual(sum("-eq 7680" in c for c, _, _ in p), 7)
        self.assertEqual(sum("bs=1280 count=6" in c for c, _, _ in p), 4)
        with self.assertRaises(ValueError):
            guest_plan("not-a-nonce")


    def test_local_short_pcm_geometry(self):
        # Real local dd reads of the same ordinary silent input; the guest
        # commands retain their exact-device and output-length checks.
        plan = guest_plan(self.nonce)
        reference = subprocess.run(
            ["dd", "if=/dev/zero", "bs=3840", "count=2"],
            capture_output=True, check=True).stdout
        self.assertEqual(len(reference), 7680)
        self.assertEqual(reference, bytes(7680))
        for command, marker, _ in plan:
            if marker.endswith(("-partial-play", "-partial-capture")):
                block, count = re.search(r"bs=([0-9]+) count=([0-9]+)", command).groups()
                self.assertEqual((int(block), int(count)), (1280, 6))
                self.assertEqual(int(block) % 4, 0)
                self.assertEqual(3840 % int(block), 0)
                result = subprocess.run(
                    ["dd", "if=/dev/zero", "bs=" + block, "count=" + count],
                    capture_output=True, check=True)
                self.assertEqual(result.stdout, reference)

    def test_duplex_exchange(self):
        plan = guest_plan(self.nonce)
        reference = bytes(7680)
        for attempt in (1, 2):
            with tempfile.TemporaryDirectory() as root:
                ref = Path(root) / "reference"
                cap = Path(root) / "capture"
                ref.write_bytes(reference)
                commands = [c for c, m, _ in plan
                            if any(m.endswith(f"-{attempt}-duplex-{stage}")
                                   for stage in ("first", "second", "close"))]
                self.assertEqual(len(commands), 3)
                host, guest = socket.socketpair()
                with host, guest:
                    host.settimeout(5)
                    script = 'sref="$1"; sc="$2"; exec 3<&"$3"; ' + " && ".join(commands)
                    with subprocess.Popen(["sh", "-c", script, "fixture", str(ref),
                                           str(cap), str(guest.fileno())],
                                          pass_fds=(guest.fileno(),), stdout=subprocess.PIPE,
                                          stderr=subprocess.PIPE) as process:
                        try:
                            guest.close()
                            for _ in range(2):
                                data = bytearray()
                                while len(data) < 3840:
                                    part = host.recv(3840 - len(data))
                                    self.assertTrue(part)
                                    data.extend(part)
                                self.assertEqual(data, bytes(3840))
                                host.sendall(bytes(3840))
                            stdout, stderr = process.communicate(timeout=5)
                            self.assertEqual(process.returncode, 0, stderr)
                            self.assertEqual(len(stdout.splitlines()), 3)
                        finally:
                            if process.poll() is None:
                                process.kill()
                                process.communicate()
                self.assertEqual(cap.read_bytes(), reference)

    def test_receipt(self):
        done = [c for c, _, _ in guest_plan(self.nonce)]
        line = "virtio_snd: PCM 48000 S16, playback 1 capture 1\r\n"
        self.assertEqual(qualification({"completed_checks": done}, line * 2, self.nonce), RECEIPT)
        for invalid in (done[:-1], done + done[:1], done[::-1],
                        [c for c in done if "partial" not in c], []):
            with self.assertRaises(ValueError):
                qualification({"completed_checks": invalid}, line * 2, self.nonce)
        for invalid in (line, line * 3, line.replace("capture 1", "capture 0") * 2):
            with self.assertRaises(ValueError):
                qualification({"completed_checks": done}, invalid, self.nonce)


if __name__ == "__main__":
    unittest.main()
