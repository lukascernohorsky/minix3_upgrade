#!/usr/bin/env python3
"""Independent ordinary 9P export and guest receipt checks."""
from pathlib import Path
import tempfile
import unittest

from qa_virtio_9p import BLOCKS, LINE, RECEIPT, create_export, files, guest_plan, qualification, verify_export


class PlanTest(unittest.TestCase):
    nonce = "uefi1234abcd"

    def test_reference(self):
        self.assertEqual(len(BLOCKS), 12600)
        self.assertEqual(BLOCKS.splitlines(), [LINE.encode()] * 300)
        self.assertEqual(files(self.nonce)["blocks"], BLOCKS)
        self.assertEqual(files(self.nonce)["test-file"], b"uefi1234abcd-p9\n")
        with self.assertRaises(ValueError):
            files("bad/non-private")

    def test_plan(self):
        plan = guest_plan(self.nonce)
        self.assertEqual(len(plan), 23)
        self.assertEqual(len({marker for _, marker, _ in plan}), 23)
        self.assertTrue(all(c.endswith(" && echo " + m) and len(c.encode("ascii")) <= 240
                            for c, m, _ in plan))
        self.assertEqual(sum("cmp " in c for c, _, _ in plan), 4)
        self.assertEqual(sum("-eq 12600" in c for c, _, _ in plan), 2)
        self.assertEqual(sum("mount -r -t virtio_9p " in c for c, _, _ in plan), 2)
        self.assertEqual(sum("umount " in c for c, _, _ in plan), 2)

    def test_receipt(self):
        done = [c for c, _, _ in guest_plan(self.nonce)]
        line = "virtio_9p: read-only export minix-ro mounted\n"
        status = {"login": True, "completed_checks": ["ordinary"] + done}
        self.assertEqual(qualification(status, line * 2, self.nonce), RECEIPT)
        for incomplete in ({**status, "login": False},
                           {**status, "completed_checks": done[:-1]},
                           {**status, "completed_checks": done + done[:1]},
                           {**status, "completed_checks": done[::-1]}):
            with self.assertRaises(ValueError):
                qualification(incomplete, line * 2, self.nonce)
        with self.assertRaises(ValueError):
            qualification(status, line, self.nonce)


class ExportTest(unittest.TestCase):
    def test_real_private_export(self):
        nonce = "uefi1234abcd"
        with tempfile.TemporaryDirectory() as work:
            root = Path(work) / "export"
            create_export(root, nonce)
            verify_export(root, nonce)
            (root / "blocks").write_bytes(BLOCKS[:-1])
            with self.assertRaises(ValueError):
                verify_export(root, nonce)
            (root / "blocks").write_bytes(BLOCKS[:-1] + b"x")
            with self.assertRaises(ValueError):
                verify_export(root, nonce)
            (root / "blocks").write_bytes(BLOCKS)
            (root / "link").unlink()
            (root / "link").symlink_to("blocks")
            with self.assertRaises(ValueError):
                verify_export(root, nonce)
            (root / "link").unlink()
            (root / "link").symlink_to("test-file")
            (root / "extra").write_text("ordinary")
            with self.assertRaises(ValueError):
                verify_export(root, nonce)
            (root / "extra").unlink()
            verify_export(root, nonce)


if __name__ == "__main__":
    unittest.main()
