"""Host tests for ESP staging, not EFI execution."""
from pathlib import Path
import struct
import tempfile
import unittest

from prepare_esp import BOOT, MODULES, PAYLOAD, stage


def fixture(path, machine, magic, subsystem=10):
    # Synthetic PE headers only, deliberately not executable.
    dos = bytearray(64)
    dos[:2] = b"MZ"
    struct.pack_into("<I", dos, 60, 64)
    pe = bytearray(24)
    pe[:4] = b"PE\0\0"
    struct.pack_into("<H", pe, 4, machine)
    struct.pack_into("<H", pe, 20, 112)
    optional = bytearray(112)
    struct.pack_into("<H", optional, 0, magic)
    struct.pack_into("<H", optional, 68, subsystem)
    path.write_bytes(dos + pe + optional)


class StageTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.kernel = root / "payload"
        self.kernel.mkdir()
        self.output = root / "esp"
        self.x64, self.ia32 = root / "x64.efi", root / "ia32.efi"
        fixture(self.x64, 0x8664, 0x20B)
        fixture(self.ia32, 0x014C, 0x10B)
        for name in PAYLOAD:
            (self.kernel / name).write_bytes(name.encode())

    def test_both_architectures_and_module_order(self):
        stage(self.output, self.kernel, self.x64, self.ia32)
        fallback = self.output / "EFI/BOOT"
        self.assertEqual((fallback / "BOOTX64.EFI").read_bytes(), self.x64.read_bytes())
        self.assertEqual((fallback / "BOOTIA32.EFI").read_bytes(), self.ia32.read_bytes())
        config = (self.output / "EFI/NetBSD/boot.cfg").read_text().splitlines()
        self.assertEqual([x for x in config if x.startswith("load=")],
                         ["load=" + BOOT + name for name in MODULES])
        for name in PAYLOAD:
            self.assertEqual((self.output / "boot/minix_default" / name).read_bytes(),
                             name.encode())

    def test_one_architecture(self):
        stage(self.output, self.kernel, self.x64)
        self.assertFalse((self.output / "EFI/BOOT/BOOTIA32.EFI").exists())

    def test_cd_profile(self):
        stage(self.output, self.kernel, self.x64, profile="cd")
        config = (self.output / "EFI/NetBSD/boot.cfg").read_text()
        self.assertIn("bootcd=1 cdproberoot=1", config)
        self.assertNotIn("rootdevname=", config)

    def test_installed_profile_uses_nested_root(self):
        stage(self.output, self.kernel, self.x64, profile="installed")
        config = (self.output / "EFI/NetBSD/boot.cfg").read_text()
        self.assertIn("rootdevname=c0d0p0s0", config)
        self.assertNotIn("bootcd=", config)

    def test_usb_profile_uses_ram_and_sata_not_cd(self):
        stage(self.output, self.kernel, self.x64, profile="usb")
        config = (self.output / "EFI/NetBSD/boot.cfg").read_text()
        self.assertIn("bootramdisk=1 ahci=yes", config)
        self.assertNotIn("cdproberoot", config)
        self.assertNotIn("rootdevname=", config)

    def test_invalid_profile(self):
        with self.assertRaises(ValueError):
            stage(self.output, self.kernel, self.x64, profile="invalid")
        self.assertFalse(self.output.exists())

    def test_no_loader(self):
        with self.assertRaises(ValueError):
            stage(self.output, self.kernel)
        self.assertFalse(self.output.exists())

    def test_wrong_architecture(self):
        with self.assertRaises(ValueError):
            stage(self.output, self.kernel, self.ia32)
        self.assertFalse(self.output.exists())

    def test_non_efi_subsystem(self):
        fixture(self.x64, 0x8664, 0x20B, 3)
        with self.assertRaises(ValueError):
            stage(self.output, self.kernel, self.x64)

    def test_missing_module(self):
        (self.kernel / MODULES[-1]).unlink()
        with self.assertRaises(ValueError):
            stage(self.output, self.kernel, self.x64)
        self.assertFalse(self.output.exists())

    def test_existing_tree_not_overwritten(self):
        self.output.mkdir()
        sentinel = self.output / "keep"
        sentinel.write_text("unchanged")
        with self.assertRaises(FileExistsError):
            stage(self.output, self.kernel, self.x64)
        self.assertEqual(sentinel.read_text(), "unchanged")


if __name__ == "__main__":
    unittest.main()
