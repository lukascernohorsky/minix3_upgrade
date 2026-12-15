#!/usr/bin/env python3
"""Verify makefs El Torito catalog bytes; does not execute EFI or BIOS code."""
import pathlib
import struct
import subprocess
import sys
import tempfile

BLOCK = 2048


def catalog(image):
    data = image.read_bytes()
    for pos in range(16 * BLOCK, len(data), BLOCK):
        vd = data[pos:pos + BLOCK]
        if len(vd) < BLOCK or vd[1:6] != b"CD001":
            break
        if vd[0] == 0 and vd[7:30] == b"EL TORITO SPECIFICATION":
            lba = struct.unpack_from("<I", vd, 71)[0]
            cat = data[lba * BLOCK:(lba + 1) * BLOCK]
            assert cat[0] == 1 and cat[30:32] == b"\x55\xaa"
            assert sum(struct.unpack("<16H", cat[:32])) % 65536 == 0
            return data, cat
        if vd[0] == 255:
            break
    raise AssertionError("El Torito boot record not found")


def check_entry(data, entry, payload):
    assert entry[:2] == b"\x88\x00"
    count, lba = struct.unpack_from("<HI", entry, 6)
    assert count == ((len(payload) + BLOCK - 1) // BLOCK) * 4
    assert data[lba * BLOCK:lba * BLOCK + len(payload)] == payload
    return lba


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: test_uefi_eltorito.py /path/to/nbmakefs")
    makefs = str(pathlib.Path(sys.argv[1]).resolve())
    with tempfile.TemporaryDirectory() as tmp:
        base = pathlib.Path(tmp)
        root = base / "root"
        root.mkdir()
        (root / "marker").write_text("MINIX")
        bios = base / "bios.img"
        efi = base / "efi.img"
        bios.write_bytes(b"B" * BLOCK)
        # Synthetic payload: the test verifies the catalog, not FAT.
        efi.write_bytes(b"E" * (2 * 1024 * 1024))

        def build(name, options):
            iso = base / (name + ".iso")
            subprocess.run([makefs, "-t", "cd9660", "-o",
                            "rockridge," + options, str(iso), str(root)],
                           check=True)
            return catalog(iso)

        data, cat = build("bios", f"bootimage=i386;{bios}")
        assert cat[1] == 0
        check_entry(data, cat[32:64], bios.read_bytes())
        assert cat[64] == 0

        data, cat = build("mixed", f"bootimage=i386;{bios},bootimage=efi;{efi}")
        assert cat[1] == 0
        bios_lba = check_entry(data, cat[32:64], bios.read_bytes())
        assert cat[64:68] == b"\x91\xef\x01\x00"
        efi_lba = check_entry(data, cat[96:128], efi.read_bytes())
        assert efi_lba == bios_lba + 1, (bios_lba, efi_lba)

        data, cat = build("efi", f"bootimage=efi;{efi}")
        assert cat[1] == 0xef
        check_entry(data, cat[32:64], efi.read_bytes())
        assert cat[64] == 0

        with efi.open("wb") as stream:
            stream.truncate(32 * 1024 * 1024)
        bad = subprocess.run([makefs, "-t", "cd9660", "-o",
                              f"bootimage=efi;{efi}", str(base / "bad.iso"),
                              str(root)], capture_output=True)
        assert bad.returncode != 0
        assert b"invalid EFI El Torito image size" in bad.stderr
    print("El Torito BIOS/EFI catalog checks passed")


if __name__ == "__main__":
    main()
