#!/usr/bin/env python3
"""Independent ordinary 9P export and guest receipt checks."""
from pathlib import Path
import os
import re
import subprocess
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
        self.assertEqual(len(plan), 42)
        self.assertEqual(len({marker for _, marker, _ in plan}), 42)
        self.assertTrue(all(c.endswith(" && echo " + m) and len(c.encode("ascii")) <= 240
                            for c, m, _ in plan))
        self.assertEqual(sum("cmp " in c for c, _, _ in plan), 10)
        self.assertEqual(sum("-eq 12600" in c for c, _, _ in plan), 2)
        self.assertEqual(sum("mount -r -t virtio_9p " in c for c, _, _ in plan), 2)
        self.assertEqual(sum("umount " in c for c, _, _ in plan), 2)


    def test_offset_nested_and_directory_references(self):
        plan = guest_plan(self.nonce)
        fixture = files(self.nonce)
        self.assertNotEqual(fixture["left/item"], fixture["right/item"])
        refs = {}
        for command, marker, _ in plan:
            for label in ("seek-reference", "tail-reference", "dir-ref"):
                if marker.endswith("-" + label):
                    body = command.split("(umask 077; ", 1)[1].split(' >"$f")', 1)[0]
                    refs[label] = subprocess.run(
                        ["sh", "-c", body], capture_output=True, check=True).stdout
        self.assertEqual(refs["seek-reference"], fixture["seek"][3072:7168])
        self.assertEqual(len(refs["seek-reference"]), 4096)
        self.assertEqual(refs["tail-reference"], fixture["seek"][8192:])
        names = sorted(name.split("/", 1)[1] for name in fixture if name.startswith("many/"))
        self.assertEqual(len(names), 128)
        self.assertEqual(refs["dir-ref"], ("\n".join(names) + "\n").encode("ascii"))
        self.assertGreater(len(refs["dir-ref"]), 4096)

        source = (os.fdopen(os.memfd_create("virtio9p-seek"), "w+b")
                  if hasattr(os, "memfd_create") else tempfile.TemporaryFile())
        with source:
            source.write(fixture["seek"])
            source.flush()
            for command, marker, _ in plan:
                for label in ("seek", "tail"):
                    if marker.endswith("-" + label + "-read"):
                        args = re.search(r"bs=1024 skip=[0-9]+ count=[0-9]+", command).group(0)
                        source.seek(0)
                        result = subprocess.run(
                            ["dd", *args.split()], stdin=source,
                            capture_output=True, check=True)
                        self.assertEqual(result.stdout, refs[label + "-reference"])
        for command, _, _ in plan:
            for shell in ("sh", "dash", "bash"):
                subprocess.run([shell, "-n"], input=command, text=True, check=True)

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
            (root / "left/item").write_bytes(b"right-ordinary\n")
            with self.assertRaises(ValueError):
                verify_export(root, nonce)
            (root / "left/item").write_bytes(b"left-ordinary\n")
            (root / "many/extra").write_text("ordinary")
            with self.assertRaises(ValueError):
                verify_export(root, nonce)
            (root / "many/extra").unlink()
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
