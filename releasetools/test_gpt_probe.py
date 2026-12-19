#!/usr/bin/env python3
"""Read-only GPT acceptance fixtures, independent of QEMU."""
import pathlib
import struct
import subprocess
import tempfile
import unittest
import uuid
import zlib

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "minix/commands/cdprobe"
SECTORS = 4096
ESP = uuid.UUID("c12a7328-f81f-11d2-ba4b-00a0c93ec93b").bytes_le
GUID = uuid.UUID("12345678-9abc-4def-8123-456789abcdef").bytes_le
DISK = uuid.UUID("87654321-abcd-4abc-9234-fedcba987654").bytes_le
OTHER = uuid.UUID("11111111-2222-4333-8444-555555555555").bytes_le


def image(overlap=False, duplicate=False, wrong_type=False, split=False, slot2=1, profile=False):
    data = bytearray(SECTORS * 512)
    data[510:512] = b"\x55\xaa"
    struct.pack_into("<B3xB3xII", data, 446, 0, 0xee, 1, SECTORS - 1)
    entries = bytearray(128 * 128)
    struct.pack_into("<16s16sQQ", entries, 0, OTHER if wrong_type else ESP, GUID, 2048, 2175)
    struct.pack_into("<16s16sQQ", entries, slot2 * 128, OTHER, GUID if duplicate else OTHER,
                     2100 if overlap else 2200, 2400)
    if profile:
        entries = bytearray(128 * 128)
        struct.pack_into("<16s16sQQ", entries, 0, ESP, GUID, 2048, 2175)
        for i, t in enumerate(("5e7d2e4b-4c60-4f60-88b4-09b296dd3ae2",
                               "e1da1aa7-9378-4d63-930a-cbd4f610ef5c",
                               "c6a1b676-7369-468e-a3f5-413b0b66ef87"), 1):
            struct.pack_into("<16s16sQQ", entries, i*128, uuid.UUID(t).bytes_le,
                             uuid.UUID(int=i+100).bytes_le, 2200+(i-1)*300, 2400+(i-1)*300)
    for backup in (False, True):
        header_lba, table_lba = (SECTORS - 1, SECTORS - 33) if backup else (1, 2)
        table = bytearray(entries)
        if split and backup:
            table[56] ^= 1
        data[table_lba * 512:table_lba * 512 + len(table)] = table
        header = bytearray(512)
        struct.pack_into("<8sIIIIQQQQ16sQIII", header, 0, b"EFI PART", 0x10000, 92,
                         0, 0, header_lba, 1 if backup else SECTORS - 1,
                         34, SECTORS - 34, DISK, table_lba, 128, 128,
                         zlib.crc32(table))
        struct.pack_into("<I", header, 16, zlib.crc32(header[:92]))
        data[header_lba*512:(header_lba+1)*512] = header
    return data


class GPTProbe(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.TemporaryDirectory()
        cls.probe = pathlib.Path(cls.work.name) / "cdprobe"
        subprocess.run(["cc", "-D_POSIX_C_SOURCE=200809L", "-std=c99", "-Wall", "-Wextra",
                        "-Werror", "-I", str(ROOT/"minix/include"), str(SRC/"cdprobe.c"), str(SRC/"gpt.c"),
                        "-o", str(cls.probe)], check=True)

    @classmethod
    def tearDownClass(cls):
        cls.work.cleanup()

    def check_image(self, data, ok=False, guid=GUID.hex()):
        raw = pathlib.Path(self.work.name) / "disk"
        raw.write_bytes(data)
        r = subprocess.run([self.probe, "-G", raw, str(SECTORS), guid],
                           capture_output=True, text=True)
        self.assertEqual(raw.read_bytes(), data, "probe must never modify image")
        if ok:
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(r.stdout, "2048 128\n")
        else:
            self.assertNotEqual(r.returncode, 0)
            self.assertEqual(r.stdout, "")

    def test_valid(self):
        self.check_image(image(), True)

    def test_bad_crc(self):
        for offset in (512+16, 1024+64, (SECTORS-1)*512+16):
            raw=image(); raw[offset]^=1
            self.check_image(raw)

    def test_inconsistent_or_invalid_entries(self):
        for kwargs in ({"overlap": True}, {"duplicate": True}, {"wrong_type": True},
                       {"split": True}):
            self.check_image(image(**kwargs))

    def test_hybrid_mbr_and_unknown_id(self):
        raw=image(); raw[466]=0x81
        self.check_image(raw)
        self.check_image(image(), guid=OTHER.hex())
        self.check_image(image(), guid="0"*32)


if __name__ == "__main__":
    unittest.main()
