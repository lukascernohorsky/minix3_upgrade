#!/usr/bin/env python3
"""Independent ordinary silent PCM qualification fixture checks."""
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
        self.assertEqual(len(p), 13)
        self.assertEqual(len({m for _, m, _ in p}), len(p))
        self.assertTrue(all(c.endswith(" && echo " + m) and len(c.encode("ascii")) <= 240
                            for c, m, _ in p))
        self.assertEqual(sum("minix-service up" in c for c, _, _ in p), 2)
        self.assertEqual(sum("minix-service down" in c for c, _, _ in p), 2)
        self.assertEqual(sum("cmp " in c for c, _, _ in p), 2)
        self.assertEqual(sum("bs=3840 count=2" in c for c, _, _ in p), 5)
        self.assertEqual(sum("-eq 7680" in c for c, _, _ in p), 3)
        with self.assertRaises(ValueError):
            guest_plan("not-a-nonce")

    def test_receipt(self):
        done = [c for c, _, _ in guest_plan(self.nonce)]
        line = "virtio_snd: PCM 48000 S16, playback 1 capture 1\r\n"
        self.assertEqual(qualification({"completed_checks": done}, line * 2, self.nonce), RECEIPT)
        for invalid in (done[:-1], done + done[:1], []):
            with self.assertRaises(ValueError):
                qualification({"completed_checks": invalid}, line * 2, self.nonce)
        for invalid in (line, line * 3, line.replace("capture 1", "capture 0") * 2):
            with self.assertRaises(ValueError):
                qualification({"completed_checks": done}, invalid, self.nonce)


if __name__ == "__main__":
    unittest.main()
