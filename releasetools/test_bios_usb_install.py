#!/usr/bin/env python3
"""Check BIOS USB qualification without starting a guest."""
import ast
import hashlib
import os
import pathlib
import re
import tempfile
import unittest
from unittest.mock import patch


class BIOSArchiveDeadlineTest(unittest.TestCase):
    def setUp(self):
        path = pathlib.Path(__file__).with_name("test_minix_bios.py")
        names = {"archive_progress", "archive_deadline", "timeout_kind"}
        nodes = [n for n in ast.parse(path.read_text()).body
                 if isinstance(n, ast.FunctionDef) and n.name in names]
        self.assertEqual(len(nodes), len(names))
        self.ns = {"re": re}
        exec(compile(ast.Module(body=nodes, type_ignores=[]), str(path), "exec"), self.ns)

    def test_only_new_archive_markers_refresh_deadline(self):
        progress = self.ns["archive_deadline"]
        seen = set()
        sha = "Setup verification: SHA512 minix-base.tgz"
        pax = "Setup verification: archive minix-base.tgz"
        self.assertEqual(progress(100, 900, 180, sha, seen), (280, [sha]))
        self.assertEqual(progress(200, 900, 280, sha, seen), (280, []))
        self.assertEqual(progress(250, 900, 280, sha + "\n" + pax, seen),
                         (430, [pax]))
        self.assertEqual(progress(420, 900, 430, "unrelated progress", seen),
                         (430, []))
        late = "Setup verification: archive minix-kernel.tgz"
        self.assertEqual(progress(890, 900, 899, late, seen), (900, [late]))
        self.assertEqual(progress(900, 900, 900, late, seen), (900, []))

    def test_installer_deadline_is_not_authentication(self):
        kind = self.ns["timeout_kind"]
        self.assertEqual(kind("installer", True), "installer-timeout")
        self.assertEqual(kind("authenticate", True), "authentication")
        self.assertEqual(kind("boot", False), "pre-kernel-timeout")
        self.assertEqual(kind("boot", True), "guest-timeout")


class BIOSUSBInstallTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = pathlib.Path(tmp.name)
        self.image = self.root / "install.img"
        self.image.write_bytes(b"USB installer fixture")
        path = pathlib.Path(__file__).with_name("test_minix_bios.py")
        node = next(n for n in ast.parse(path.read_text()).body
                    if isinstance(n, ast.FunctionDef) and n.name == "test_bios_usb_installer")
        self.calls = []
        self.failure = None
        self.ns = {"os": os, "pathlib": pathlib, "tempfile": tempfile,
                   "hashlib": hashlib, "bios_profile": "eee1000h-2g-up", "boot": self.boot}
        exec(compile(ast.Module(body=[node], type_ignores=[]), str(path), "exec"), self.ns)
        self.environment = patch.dict(os.environ, {"RUNNER_TEMP": tmp.name})
        self.environment.start()
        self.addCleanup(self.environment.stop)

    def boot(self, label, args, **flags):
        self.calls.append((label, args, flags))
        target = pathlib.Path(args[args.index("-drive") + 1].split(",")[0][5:])
        if flags.get("install"):
            self.assertTrue(flags["ram_installer"])
            self.assertEqual(target.stat().st_size, 4*1024**3)
            with target.open("rb") as f:
                self.assertEqual(f.read(512), bytes(512))
            self.assertIn("ich9-usb-ehci1,id=usb", args)
            self.assertIn("usb-storage,bus=usb.0,drive=stick,bootindex=1", args)
            self.assertNotIn("-cdrom", args)
            self.assertNotIn("-kernel", args)
            if self.failure == "setup":
                return {"rebooted": False, "login": False}
            if self.failure != "mbr":
                mbr = bytearray(512)
                mbr[450] = 0x81
                mbr[458] = 32
                mbr[510:] = b"\x55\xaa"
                with target.open("r+b") as f:
                    f.write(mbr)
            if self.failure == "source":
                self.image.write_bytes(b"changed")
            return {"rebooted": True, "login": True}
        self.assertEqual(flags, {"installed": True})
        self.assertEqual(len(args), 4)
        self.assertEqual(args[-2:], ["-boot", "c"])
        self.assertNotIn(str(self.image), " ".join(args))
        return {"login": True}

    def run_probe(self):
        return self.ns["test_bios_usb_installer"](self.image)

    def test_exact_native_usb_and_independent_disk(self):
        result = self.run_probe()
        self.assertTrue(result["installed"]["login"] and result["source_unchanged"])
        self.assertEqual(len(self.calls), 2)

    def test_setup_failure_stops(self):
        self.failure = "setup"
        result = self.run_probe()
        self.assertFalse(result["installed"]["login"])
        self.assertEqual(len(self.calls), 1)

    def test_blank_target_cannot_satisfy_installation(self):
        self.failure = "mbr"
        result = self.run_probe()
        self.assertFalse(result["installed"]["login"])
        self.assertEqual(len(self.calls), 1)

    def test_source_change_detected(self):
        self.failure = "source"
        self.assertFalse(self.run_probe()["source_unchanged"])

    def test_reject_reference_profile_and_symlink(self):
        self.ns["bios_profile"] = "reference"
        with self.assertRaises(ValueError):
            self.run_probe()
        self.ns["bios_profile"] = "eee1000h-2g-up"
        link = self.root / "link.img"
        link.symlink_to(self.image)
        with self.assertRaises(ValueError):
            self.ns["test_bios_usb_installer"](link)
        self.assertFalse(self.calls)


if __name__ == "__main__":
    unittest.main()
