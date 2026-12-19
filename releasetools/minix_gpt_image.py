"""Independent validation of the native MINIX GPT installation profile."""
import hashlib
import struct
import uuid
import zlib
from typing import NamedTuple

SECTOR = 512
ALIGN = 2048
ROLES = tuple(uuid.UUID(s).bytes_le for s in (
    "c12a7328-f81f-11d2-ba4b-00a0c93ec93b",
    "5e7d2e4b-4c60-4f60-88b4-09b296dd3ae2",
    "e1da1aa7-9378-4d63-930a-cbd4f610ef5c",
    "c6a1b676-7369-468e-a3f5-413b0b66ef87"))


class GPTImage(NamedTuple):
    metadata_hash: bytes
    esp_hash: bytes
    esp_guid: str


def inspect_gpt_image(path):
    """Check both copies and FAT32 on a disposable installed raw image."""
    size = path.stat().st_size
    sectors = size // SECTOR

    def require(condition, reason):
        if not condition:
            raise RuntimeError("invalid native GPT image: " + reason)

    require(path.is_file() and not path.is_symlink() and size % SECTOR == 0
            and sectors >= 2 * ALIGN, "invalid image size or type")
    with path.open("rb") as stream:
        def read(lba, count):
            stream.seek(lba * SECTOR)
            result = stream.read(count * SECTOR)
            require(len(result) == count * SECTOR, "short read")
            return result

        mbr = read(0, 1)
        require(mbr[510:] == b"\x55\xaa" and mbr[450] == 0xee and
                struct.unpack_from("<II", mbr, 454) ==
                (1, min(sectors - 1, 0xffffffff)) and not any(mbr[462:510]),
                "protective MBR")
        copies = []
        for lba, other, table in ((1, sectors-1, 2),
                                  (sectors-1, 1, sectors-33)):
            head = bytearray(read(lba, 1))
            require(head[:8] == b"EFI PART" and
                    struct.unpack_from("<II", head, 8) == (0x10000, 92) and
                    struct.unpack_from("<QQ", head, 24) == (lba, other) and
                    struct.unpack_from("<QQ", head, 40) == (34, sectors - 34) and
                    struct.unpack_from("<QII", head, 72) == (table, 128, 128),
                    "header geometry")
            crc, = struct.unpack_from("<I", head, 16)
            struct.pack_into("<I", head, 16, 0)
            require(zlib.crc32(head[:92]) == crc, "header CRC")
            entries = read(table, 32)
            require(zlib.crc32(entries) == struct.unpack_from("<I", head, 88)[0],
                    "table CRC")
            copies.append((bytes(head[40:72]), entries))
        require(copies[0] == copies[1], "primary/backup mismatch")
        layout, entries = copies[0]
        ids = [layout[16:32]]
        require(not any(entries[4*128:]), "unexpected additional partitions")
        first = ALIGN
        for i, role in enumerate(ROLES):
            kind, ident, start, end = struct.unpack_from("<16s16sQQ", entries, i*128)
            count = end - start + 1
            require(kind == role and start == first and count > 0 and
                    start % ALIGN == count % ALIGN == 0,
                    "partition role or geometry")
            if i == 0:
                require(count == 131072, "ESP size")
                esp_start, esp_count = start, count
            ids.append(ident)
            first = end + 1
        require(first == (sectors // ALIGN - 1) * ALIGN,
                "unexpected end of profile")
        require(len(set(ids)) == 5 and all(any(ident) for ident in ids),
                "partition identities")
        fat = read(esp_start, 1)
        require(fat[510:] == b"\x55\xaa" and fat[82:90] == b"FAT32   ",
                "ESP boot sector")
        meta = hashlib.sha256(read(0, ALIGN) + read(sectors-ALIGN, ALIGN))
        digest = hashlib.sha256()
        for start in range(esp_start, esp_start + esp_count, ALIGN):
            digest.update(read(start, ALIGN))
        return GPTImage(meta.digest(), digest.digest(), ids[1].hex())
