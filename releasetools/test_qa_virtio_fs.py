#!/usr/bin/env python3
"""Model checks for the private FS fixture, not a guest qualification."""
from pathlib import Path
import os
import re
import shlex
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
        self.assertEqual(len(plan), 48)
        self.assertEqual(sum("wc -c" in command and "cat " in command for command, _, _ in plan), 2)
        self.assertEqual(sum("cmp " in command for command, _, _ in plan), 10)
        self.assertEqual(len({marker for _, marker, _ in plan}), len(plan))
        for command, _, _ in plan:
            self.assertLessEqual(len(command.encode("ascii")), 240)
            for shell in ("sh", "dash", "bash"):
                subprocess.run([shell, "-n"], input=command, text=True, check=True)
        for bad in ("", "evil;echo", "a" * 25, "../"):
            with self.assertRaises(ValueError):
                guest_plan(bad)


    def test_offset_and_directory_references(self):
        plan = guest_plan("uefi12345678")
        refs = {}
        for command, marker, _ in plan:
            for label in ("seek-reference", "tail-reference", "dir-ref"):
                if marker.endswith("-" + label):
                    # Run the actual shell-generated reference body without
                    # its guest output path. Compare independently generated
                    # expected host export bytes.
                    body = command.split("(umask 077; ", 1)[1].split(' >"$f")', 1)[0]
                    refs[label] = subprocess.run(
                        ["sh", "-c", body], capture_output=True, check=True).stdout
        self.assertEqual(refs["seek-reference"], FILES["seek"][3072:7168])
        self.assertEqual(len(refs["seek-reference"]), 4096)
        self.assertEqual(refs["tail-reference"], FILES["seek"][8192:])
        names = sorted(name.split("/", 1)[1] for name in FILES if name.startswith("many/"))
        self.assertEqual(len(names), 128)
        self.assertEqual(refs["dir-ref"], ("\n".join(names) + "\n").encode("ascii"))
        self.assertGreater(len(refs["dir-ref"]), 4096)

        # Real seekable local anonymous file. CI uses Linux memfd; other
        # hosts may use an ordinary private temporary file instead.
        fixture = (os.fdopen(os.memfd_create("virtiofs-seek"), "w+b")
                   if hasattr(os, "memfd_create") else tempfile.TemporaryFile())
        with fixture as source:
            source.write(FILES["seek"])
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

    def test_independent_open_and_ordinary_nested_reads(self):
        nonce = "uefi12345678"
        labels = ("nested-distinct", "independent-open", "reopen", "empty-read")
        self.assertNotEqual(FILES["nested/left/item"], FILES["nested/right/item"])
        self.assertEqual(FILES["empty"], b"")
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "export"
            create_export(root)
            done = []
            for command, marker, _ in guest_plan(nonce):
                if marker.endswith(labels):
                    # Only substitute the private mount path; execute the
                    # actual shell descriptor/read commands on the fixture.
                    local = command.replace(f"/mnt/{nonce}-fs", shlex.quote(str(root)))
                    result = subprocess.run(
                        ["sh", "-c", local], capture_output=True, check=True)
                    self.assertEqual(result.stdout, (marker + "\n").encode("ascii"))
                    done.append(marker)
            self.assertEqual(done, [f"{nonce}-fs-{i}-{label}"
                                    for i in (1, 2) for label in labels])
            self.assertTrue(verify_export(root))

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
