#!/usr/bin/env python3
"""Host-only checks of independent Xen HVM configuration and disk copies."""
from pathlib import Path
import tempfile
import unittest

from prepare_minix_xen import prepare


class XenHVMTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.image = self.root / "source.img"
        mbr = bytearray(512)
        mbr[450] = 0x81
        mbr[510:] = b"\x55\xaa"
        self.original = bytes(mbr) + b"original"
        self.image.write_bytes(self.original)

    def test_bios_copy_one_cpu(self):
        out = self.root / "bios"
        cfg, name = prepare(self.image, out, "seabios", "ide", 1)
        self.assertIn(f'name = "{name}"', cfg.read_text())
        self.assertIn('type = "hvm"', cfg.read_text())
        self.assertIn('bios = "seabios"', cfg.read_text())
        self.assertIn('hdtype = "ide"', cfg.read_text())
        self.assertIn("vcpus = 1", cfg.read_text())
        self.assertIn(f"target={out / 'disk.img'}", cfg.read_text())
        self.assertIn("vif = []", cfg.read_text())
        self.assertIn('vnclisten = "127.0.0.1"', cfg.read_text())
        self.assertEqual((out / "disk.img").read_bytes(), self.original)
        (out / "disk.img").write_bytes(b"guest write")
        self.assertEqual(self.image.read_bytes(), self.original)

    def test_uefi_ahci_smp(self):
        cfg, _ = prepare(self.image, self.root / "uefi", "ovmf", "ahci", 4)
        self.assertIn('bios = "ovmf"', cfg.read_text())
        self.assertIn('hdtype = "ahci"', cfg.read_text())
        self.assertIn("vcpus = 4", cfg.read_text())

    def test_refuse_existing_destination(self):
        out = self.root / "existing"
        out.mkdir()
        (out / "sentinel").write_bytes(b"keep")
        with self.assertRaises(FileExistsError):
            prepare(self.image, out, "seabios", "ide", 1)
        self.assertEqual((out / "sentinel").read_bytes(), b"keep")

    def test_refuse_symlink_non_mbr_and_config_metacharacters(self):
        link = self.root / "link"
        link.symlink_to(self.image)
        for source, output in (
            (link, self.root / "test"),
            (self.image, self.root / 'bad"dir'),
        ):
            with self.assertRaises(ValueError):
                prepare(source, output, "seabios", "ide", 1)
            self.assertFalse(output.exists())
        self.image.write_bytes(b"not an MBR"*100)
        with self.assertRaises(ValueError):
            prepare(self.image, self.root / "test", "seabios", "ide", 1)


if __name__ == "__main__":
    unittest.main()
