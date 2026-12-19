#!/usr/bin/env python3
"""Exercise the actual GPT writer on regular/sparse files only."""
import pathlib
import struct
import subprocess
import tempfile
import unittest
import uuid
import zlib

from minix_gpt_image import inspect_gpt_image

ROOT = pathlib.Path(__file__).resolve().parents[1]
SECTOR = 512
MIB = 1024**2
TIB = 1024**4
ROLE = [
    uuid.UUID("c12a7328-f81f-11d2-ba4b-00a0c93ec93b").bytes_le,
    uuid.UUID("5e7d2e4b-4c60-4f60-88b4-09b296dd3ae2").bytes_le,
    uuid.UUID("e1da1aa7-9378-4d63-930a-cbd4f610ef5c").bytes_le,
    uuid.UUID("c6a1b676-7369-468e-a3f5-413b0b66ef87").bytes_le,
]


class GPTSetup(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.TemporaryDirectory()
        path = pathlib.Path(cls.work.name)
        cls.writer, cls.probe = path / "gptsetup", path / "cdprobe"
        flags = ["cc", "-D_POSIX_C_SOURCE=200809L", "-std=c99", "-Wall",
                 "-Wextra", "-Werror", "-I", str(ROOT / "minix/include")]
        subprocess.run(flags + [str(ROOT / "minix/commands/gptsetup/gptsetup.c"),
                                "-o", str(cls.writer)], check=True)
        src = ROOT / "minix/commands/cdprobe"
        subprocess.run(flags + [str(src / "cdprobe.c"), str(src / "gpt.c"),
                                "-o", str(cls.probe)], check=True)

    @classmethod
    def tearDownClass(cls):
        cls.work.cleanup()

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(dir=self.work.name)
        self.disk = pathlib.Path(self.temp.name) / "disk"

    def tearDown(self):
        self.temp.cleanup()

    def image(self, size=512*MIB):
        with self.disk.open("wb") as stream:
            stream.truncate(size)

    def invoke(self, *args, good=True):
        result = subprocess.run([self.writer, *map(str, args)],
                                text=True, capture_output=True)
        if good:
            self.assertEqual(result.returncode, 0, result.stderr)
            return result.stdout.strip().split()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")

    def modify(self, offset, data):
        with self.disk.open("r+b") as stream:
            stream.seek(offset)
            stream.write(data)

    def read_at(self, offset, count):
        with self.disk.open("rb") as stream:
            stream.seek(offset)
            return stream.read(count)

    def audit(self, size, fields):
        sectors = size // SECTOR
        mbr = self.read_at(0, SECTOR)
        self.assertEqual(mbr[510:], b"\x55\xaa")
        self.assertEqual(mbr[450], 0xee)
        self.assertEqual(struct.unpack_from("<II", mbr, 454),
                         (1, min(sectors-1, 0xffffffff)))
        self.assertEqual(mbr[462:510], bytes(48))
        ids, copies = [], []
        for lba, other, table in [(1, sectors-1, 2),
                                  (sectors-1, 1, sectors-33)]:
            h = bytearray(self.read_at(lba*SECTOR, SECTOR))
            self.assertEqual(h[:8], b"EFI PART")
            self.assertEqual(struct.unpack_from("<QQ", h, 24), (lba, other))
            self.assertEqual(struct.unpack_from("<Q", h, 72)[0], table)
            self.assertEqual(struct.unpack_from("<II", h, 80), (128, 128))
            crc, = struct.unpack_from("<I", h, 16)
            struct.pack_into("<I", h, 16, 0)
            self.assertEqual(zlib.crc32(h[:92]), crc)
            entries = self.read_at(table*SECTOR, 128*128)
            self.assertEqual(zlib.crc32(entries), struct.unpack_from("<I", h, 88)[0])
            copies.append((bytes(h[56:72]), entries))
        self.assertEqual(copies[0], copies[1])
        disk_id, entries = copies[0]
        ids.append(disk_id)
        first = 2048
        for i, count in enumerate(map(int, fields[:4])):
            kind, ident, start, end = struct.unpack_from("<16s16sQQ", entries, i*128)
            self.assertEqual(kind, ROLE[i])
            self.assertEqual((start, end), (first, first+count-1))
            self.assertEqual(start % 2048, 0)
            first = end+1
            ids.append(ident)
        self.assertEqual(len(set(ids)), 5)
        for ident in ids:
            self.assertEqual(uuid.UUID(bytes_le=ident).version, 4)
        self.assertEqual(entries[16:32].hex(), fields[4])
        self.assertEqual(entries[4*128:], bytes((128-4)*128))
        self.assertGreaterEqual(sectors-first, 2048)
        out = subprocess.check_output([self.probe, "-G", self.disk, str(sectors),
                                       fields[4]], text=True)
        self.assertEqual(out.strip(), "2048 131072")

    def test_create_and_reinspect(self):
        self.image()
        self.modify(100*MIB, b"sentinel")  # not partition metadata
        planned = self.invoke("plan", self.disk, 128, 64, 128)
        self.assertEqual(self.read_at(0, SECTOR), bytes(SECTOR))
        created = self.invoke("create", self.disk, 128, 64, 128, self.disk)
        self.assertEqual(planned, created[:4])
        self.assertEqual(created, self.invoke("inspect", self.disk))
        self.audit(512*MIB, created)
        self.assertEqual(self.read_at(100*MIB, 8), b"sentinel")
        protected = self.read_at(0, 34*SECTOR)
        self.invoke("create", self.disk, 128, 64, 128, self.disk, good=False)
        self.assertEqual(self.read_at(0, 34*SECTOR), protected)
        self.assertEqual(created, self.invoke("inspect", self.disk))

    def test_installed_gpt_image_identity(self):
        self.image()
        fields = self.invoke("create", self.disk, 128, 64, 128, self.disk)
        with self.assertRaisesRegex(RuntimeError, "ESP boot sector"):
            inspect_gpt_image(self.disk)
        fat = bytearray(SECTOR)
        fat[82:90] = b"FAT32   "
        fat[510:512] = b"\x55\xaa"
        self.modify(MIB, fat)
        before = inspect_gpt_image(self.disk)
        self.assertEqual(before.esp_guid, fields[4])
        self.modify(MIB + SECTOR, b"new payload")
        after = inspect_gpt_image(self.disk)
        self.assertEqual(before.metadata_hash, after.metadata_hash)
        self.assertNotEqual(before.esp_hash, after.esp_hash)
        self.modify(100, b"X")
        changed = inspect_gpt_image(self.disk)
        self.assertNotEqual(after.metadata_hash, changed.metadata_hash)
        self.modify(512*MIB - SECTOR + 16, bytes(4))
        with self.assertRaisesRegex(RuntimeError, "header CRC"):
            inspect_gpt_image(self.disk)

    def test_sparse_three_tib(self):
        self.image(3*TIB)
        fields = self.invoke("create", self.disk, 128, 64, 128, self.disk)
        self.assertGreater(int(fields[3]), 0xffffffff)
        self.audit(3*TIB, fields)
        self.assertEqual(fields, self.invoke("inspect", self.disk))

    def test_refusals(self):
        self.image()
        self.invoke("create", self.disk, 128, 64, 128, "wrong", good=False)
        for bad in ["0", "-1", "1.5", "18446744073709551616", "99999999"]:
            self.invoke("plan", self.disk, 128, bad, 128, good=False)
        self.assertEqual(self.read_at(0, SECTOR), bytes(SECTOR))
        self.modify(512*MIB-512, b"x")
        self.invoke("create", self.disk, 128, 64, 128, self.disk, good=False)
        self.assertEqual(self.read_at(0, SECTOR), bytes(SECTOR))
        self.modify(512*MIB-512, b"\0")
        self.modify(1024, b"x")
        self.invoke("create", self.disk, 128, 64, 128, self.disk, good=False)
        self.assertEqual(self.read_at(1024, 1), b"x")
        self.image(64*MIB)
        self.invoke("plan", self.disk, 128, 64, 128, good=False)
        self.image(512*MIB+1)
        self.invoke("plan", self.disk, 128, 64, 128, good=False)

    def test_corruption(self):
        self.image()
        self.invoke("create", self.disk, 128, 64, 128, self.disk)
        self.modify(512*MIB-512+16, b"\0\0\0\0")
        self.invoke("inspect", self.disk, good=False)

    def test_unique_guids(self):
        self.image()
        one = self.invoke("create", self.disk, 128, 64, 128, self.disk)
        self.image()
        two = self.invoke("create", self.disk, 128, 64, 128, self.disk)
        self.assertNotEqual(one[4], two[4])


if __name__ == "__main__":
    unittest.main()
