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
        for media, size, fat in (("hdd", 67108864, 32),
                                  ("iso", 16777216, 16)):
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
            assert bpb[82:90] == b"FAT32   " if fat == 32 else bpb[54:62] == b"FAT16   "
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
            before = image.stat().st_size
            cmd[5] = str(root / "missing.efi")
            assert subprocess.run(cmd, capture_output=True).returncode != 0
            assert image.stat().st_size == before
    print("Native makefs FAT16/FAT32 ESP checks passed")

if __name__ == "__main__":
    main()
