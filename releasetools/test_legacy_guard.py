#!/usr/bin/env python3
"""Exercise the actual MBR-editor guard using only disposable files."""
import hashlib
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SECTOR = 512
SRC = r'''
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include "legacy_guard.h"
int main(int argc, char **argv)
{
    int fd = open(argv[1], O_RDONLY);
    if (fd < 0 || argc != 3) return 99;
    if (strcmp(argv[2], "stale") == 0) {
        unsigned char original[512] = {0};
        printf("%d\n", legacy_guard_same_sector(fd, 0, original));
    } else {
        printf("%d\n", legacy_guard_scan(fd, strtoull(argv[2], NULL, 10)));
    }
    close(fd);
    return 0;
}
'''


class LegacyGuard(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.TemporaryDirectory()
        path = Path(cls.work.name)
        cls.bin = path / "guard"
        src = path / "guard.c"
        src.write_text(SRC)
        subprocess.run(["cc", "-D_POSIX_C_SOURCE=200809L", "-std=c99",
                        "-Wall", "-Wextra", "-Werror",
                        "-I", str(ROOT / "minix/commands/part"),
                        str(src), "-o", str(cls.bin)], check=True)

    @classmethod
    def tearDownClass(cls):
        cls.work.cleanup()

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(dir=self.work.name)
        self.image = Path(self.temp.name) / "disk"
        self.size = 128 * SECTOR
        with self.image.open("wb") as disk:
            disk.truncate(self.size)

    def tearDown(self):
        self.temp.cleanup()

    def patch(self, offset, data):
        with self.image.open("r+b") as disk:
            disk.seek(offset)
            disk.write(data)

    def check(self, expected, size=None):
        output = subprocess.check_output(
            [self.bin, self.image, str(self.size if size is None else size)],
            text=True)
        self.assertEqual(int(output), expected)

    def test_blank_and_legacy_mbr(self):
        self.check(0)
        self.patch(450, b"\x81")
        self.patch(510, b"\x55\xaa")
        self.check(0)

    def test_protective_and_hybrid_all_slots_even_without_signature(self):
        for slot in range(4):
            self.patch(450 + 16 * slot, b"\xee")
            self.check(1)
            self.patch(510, b"\x55\xaa")
            self.check(1)
            self.patch(510, bytes(2))
            self.patch(450 + 16 * slot, bytes(1))

    def test_primary_or_backup_gpt_magic_without_mbr(self):
        self.patch(SECTOR, b"EFI PART")
        digest = hashlib.sha256(self.image.read_bytes()).digest()
        self.check(1)
        self.assertEqual(digest, hashlib.sha256(self.image.read_bytes()).digest())
        self.patch(SECTOR, bytes(8))
        self.patch(self.size - SECTOR, b"EFI PART")
        self.check(1)

    def test_efi_mbr_in_all_slots(self):
        self.patch(510, b"\x55\xaa")
        for slot in range(4):
            self.patch(450 + 16 * slot, b"\xef")
            self.check(2)
            self.patch(450 + 16 * slot, bytes(1))

    def test_short_read_unaligned_and_oversize(self):
        for size in (0, 512, self.size + 1, self.size + 512, 3 * 1024**4):
            self.check(3, size)

    def test_backup_header_beyond_32bit_byte_offset(self):
        self.size = 8 * 1024**3
        with self.image.open("r+b") as disk:
            disk.truncate(self.size)
        self.check(0)
        self.patch(self.size - SECTOR, b"EFI PART")
        self.check(1)

    def test_stale_table(self):
        self.assertEqual(subprocess.check_output(
            [self.bin, self.image, "stale"], text=True).strip(), "1")
        self.patch(446, b"\x80")
        self.assertEqual(subprocess.check_output(
            [self.bin, self.image, "stale"], text=True).strip(), "0")


if __name__ == "__main__":
    unittest.main()
