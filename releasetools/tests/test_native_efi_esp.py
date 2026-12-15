#!/usr/bin/env python3
"""Check ESP content with independent FAT readers, no production boot claim."""
import pathlib
import struct
import subprocess
import sys
import tempfile

def main():
    makefs = str(pathlib.Path(sys.argv[1]).resolve())
    script = pathlib.Path(__file__).resolve().parents[1] / "native_efi_esp.sh"
    with tempfile.TemporaryDirectory() as d:
        root = pathlib.Path(d)
        loader = root / "x64.efi"
        ia32 = root / "ia32.efi"
        cfg = root / "boot.cfg"
        loader.write_bytes(b"synthetic x64 payload\0" * 123)
        ia32.write_bytes(b"synthetic ia32 payload\0" * 78)
        cfg.write_bytes(b"timeout=5\n")
        empty = root / "empty"
        empty.mkdir()
        # Invalid FAT32 geometry must fail even when a file of the
        # requested size was already created by mkfs_msdos.
        bad = subprocess.run([makefs, "-t", "msdos", "-S", "512",
                              "-s", "67108864", "-o",
                              "fat_type=32,sectors_per_cluster=8",
                              str(root / "bad.img"), str(empty)],
                             capture_output=True)
        assert bad.returncode != 0, bad.stdout
        assert b"too few clusters" in bad.stderr, bad.stderr
        # The previous automatic calculation produced 1008 FAT sectors:
        # only 129024 entries for 129024 data clusters PLUS two reserved.
        bad = subprocess.run([makefs, "-t", "msdos", "-S", "512",
                              "-s", "67108864", "-o",
                              "fat_type=32,sectors_per_cluster=1,sectors_per_fat=1008",
                              str(root / "undersized-fat.img"), str(empty)],
                             capture_output=True)
        assert bad.returncode != 0, bad.stdout
        assert b"sectors/FAT too small" in bad.stderr, bad.stderr
        for media, size, fat, spc in (("hdd", 67108864, 32, 1),
                                       ("iso", 16777216, 16, 2)):
            image = root / (media + ".img")
            cmd = ["sh", str(script), makefs, media, str(image),
                   str(loader), str(cfg)]
            if media == "hdd":
                cmd.append(str(ia32))
            subprocess.run(cmd, check=True)
            assert image.stat().st_size == size
            with image.open("rb") as f:
                bpb = f.read(512)
            assert bpb[510:512] == b"\x55\xaa"
            assert struct.unpack_from("<H", bpb, 11)[0] == 512
            assert bpb[13] == spc
            reserved = struct.unpack_from("<H", bpb, 14)[0]
            fats = bpb[16]
            entries = struct.unpack_from("<H", bpb, 17)[0]
            fat_sectors = (struct.unpack_from("<I", bpb, 36)[0] if fat == 32
                           else struct.unpack_from("<H", bpb, 22)[0])
            total = (struct.unpack_from("<H", bpb, 19)[0] or
                     struct.unpack_from("<I", bpb, 32)[0])
            clusters = (total - reserved - fats * fat_sectors -
                        (entries * 32 + 511) // 512) // spc
            assert fat_sectors * 512 * 8 // fat >= clusters + 2
            # Verify auto-sizing is minimal for this geometry.
            previous_clusters = (total - reserved - fats * (fat_sectors - 1) -
                                 (entries * 32 + 511) // 512) // spc
            assert (fat_sectors - 1) * 512 * 8 // fat < previous_clusters + 2
            if fat == 32:
                assert bpb[82:90] == b"FAT32   " and clusters >= 65525
            else:
                assert bpb[54:62] == b"FAT16   " and 4085 <= clusters < 65525
            subprocess.run(["fsck.fat", "-n", str(image)], check=True)
            for path, source in (("EFI/BOOT/BOOTX64.EFI", loader),
                                 ("EFI/NetBSD/boot.cfg", cfg)):
                got = subprocess.check_output(["mtype", "-i", str(image), "::/" + path])
                assert got == source.read_bytes(), path
            result = subprocess.run(["mtype", "-i", str(image),
                         "::/EFI/BOOT/BOOTIA32.EFI"], capture_output=True)
            if media == "hdd":
                assert result.returncode == 0 and result.stdout == ia32.read_bytes()
            else:
                assert result.returncode != 0
            before = image.read_bytes()
            cmd[5] = str(root / "missing.efi")
            assert subprocess.run(cmd, capture_output=True).returncode != 0
            assert image.read_bytes() == before
    print("Native makefs FAT16/FAT32 ESP checks passed")

if __name__ == "__main__":
    main()
