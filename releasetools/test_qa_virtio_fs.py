#!/usr/bin/env python3
"""Model checks for the private FS fixture, not a guest qualification."""
from pathlib import Path
import stat
from types import SimpleNamespace
from unittest.mock import patch
import subprocess
import tempfile
import unittest

from qa_virtio_fs import (FILES, RECEIPT, create_export, verify_export,
                         qemu_options, guest_plan, qualification)


class VirtioFsFixture(unittest.TestCase):
    def test_exact_export(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "export"
            create_export(root)
            self.assertTrue(verify_export(root))
            self.assertGreater(len(FILES["blocks"]), 2 * 4096)
            with self.assertRaises(FileExistsError):
                create_export(root)
            (root / "blocks").write_bytes(b"modified")
            with self.assertRaises(ValueError):
                verify_export(root)

    def test_no_links_and_no_extra_entries(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "export"
            create_export(root)
            (root / "extra").write_bytes(b"extra")
            with self.assertRaises(ValueError):
                verify_export(root)
            (root / "extra").unlink()
            (root / "test-file").unlink()
            (root / "test-file").symlink_to("nested/item")
            with self.assertRaises(ValueError):
                verify_export(root)

    def test_socket_options(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "fs.sock"
            # Pure option model. The real hosted entry point requires
            # an actual Unix socket created by virtiofsd.
            with patch.object(Path, "lstat", return_value=SimpleNamespace(st_mode=stat.S_IFSOCK | 0o600)):
                opts = qemu_options(path)
            self.assertIn("memory-backend-memfd,id=minixfsmem,share=on,size=512M", opts)
            self.assertIn("node,memdev=minixfsmem", opts)
            self.assertIn("socket,id=minixfs,path=" + str(path), opts)
            self.assertIn("vhost-user-fs-pci,chardev=minixfs,tag=minix-ro,num-request-queues=1", opts)
            link = Path(folder) / "link"
            link.symlink_to(path)
            with self.assertRaises(ValueError):
                qemu_options(link)
            with self.assertRaises(ValueError):
                qemu_options("fs.sock")
            regular = Path(folder) / "file"
            regular.touch()
            with self.assertRaises(ValueError):
                qemu_options(regular)

    def test_guest_commands(self):
        plan = guest_plan("uefi12345678")
        self.assertEqual(len(plan), 25)
        self.assertEqual(sum("wc -c" in command and "cat " in command for command, _, _ in plan), 2)
        self.assertEqual(sum("cmp " in command for command, _, _ in plan), 4)
        self.assertEqual(len({marker for _, marker, _ in plan}), len(plan))
        for command, _, _ in plan:
            self.assertLessEqual(len(command.encode("ascii")), 240)
            for shell in ("sh", "dash", "bash"):
                subprocess.run([shell, "-n"], input=command, text=True, check=True)
        for bad in ("", "evil;echo", "a" * 25, "../"):
            with self.assertRaises(ValueError):
                guest_plan(bad)

    def test_receipt_requires_complete_ordered_guest_and_driver(self):
        nonce = "uefi12345678"
        commands = [command for command, _, _ in guest_plan(nonce)]
        serial = ("virtio_fs: negotiated FUSE 7.31 (no optional flags)\n"
                  "virtio_fs: read-only export minix-ro mounted\n") * 2
        status = {"login": True, "completed_checks": ["ordinary boot"] + commands}
        self.assertEqual(qualification(status, serial, nonce), RECEIPT)
        for failed in (commands[:-1], commands[::-1], commands + commands[:1],
                       commands[1:], [commands[0]] + commands):
            with self.assertRaises(ValueError):
                qualification({"login": True, "completed_checks": failed}, serial, nonce)
        for output in ("", serial.splitlines()[0], serial * 2):
            with self.assertRaises(ValueError):
                qualification(status, output, nonce)
        with self.assertRaises(ValueError):
            qualification({"login": False, "completed_checks": commands}, serial, nonce)


if __name__ == "__main__":
    unittest.main()
