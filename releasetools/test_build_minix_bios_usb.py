#!/usr/bin/env python3
"""Exercise the actual BIOS USB builder with small stand-ins for cross tools."""
import hashlib
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest

from test_build_minix_uefi_usb import TOOLS
from prepare_esp import PAYLOAD

REPO = Path(__file__).resolve().parent.parent


class BIOSUSBPackagerTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.src = root / "src"
        self.src.mkdir()
        self.output = root / "installer.img"
        tools = root / "tools"
        tools.mkdir()
        obj = root / "obj.i386"
        dest = obj / "destdir.i386"
        boot = dest / "boot/minix/.temp"
        boot.mkdir(parents=True)
        for name in PAYLOAD:
            (boot / name).write_bytes(b"fixture module")
        self.boot = boot
        mdec = dest / "usr/mdec"
        mdec.mkdir(parents=True)
        (mdec / "boot_monitor").write_bytes(b"monitor")
        (mdec / "bootxx_minixfs3").write_bytes(b"bootxx")
        sets = obj / "releasedir/i386/binary/sets"
        sets.mkdir(parents=True)
        self.manifest = sets / "SHA512"
        for name in ("minix-base.tgz", "minix-kernel.tgz"):
            (sets / name).write_bytes(name.encode())
        self.manifest.write_text("".join(
            f"SHA512 ({p.name}) = {hashlib.sha512(p.read_bytes()).hexdigest()}\n"
            for p in sorted(sets.glob("*.tgz"))))
        (sets / "MD5").write_text("fixture")
        self.env = {**os.environ, "PATH": f"{tools}:{os.environ['PATH']}",
                    "CREATE_IMAGE_ONLY": "1", "CROSS_TOOLS": str(tools),
                    "BUILDSH": "./must-not-build", "RELEASE_VERSION": "test",
                    "IMG": str(self.output), "OBJ": str(obj), "RC": "/nonexistent"}
        self.env.pop("RAMDISK_SIZE", None)
        (self.src / "must-not-build").write_text("exit 97\n")
        for rel in ("releasetools/x86_usbimage.sh", "releasetools/image.defaults",
                    "releasetools/image.functions", "releasetools/release/cd/etc/issue",
                    "releasetools/release/cd/README.TXT", "minix/drivers/storage/ramdisk/rc"):
            target = self.src / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(REPO / rel, target)

        # Real shell flow, mocked filesystem and boot code tools. The mock
        # records and validates all inputs; it is not a QEMU or MFS test.
        scripts = dict(TOOLS)
        # The shared UEFI fixture deliberately requires a packaged ESP.
        # Legacy BIOS has no ESP: inspect the two BIOS prototypes instead,
        # while retaining the real builder's checks of sets and boot media.
        scripts["nbtoproto"] = """test "$#" = 4 && test "$1" = -b && test "$3" = -o
          cat > "$4"
          if grep -Fq 'uefi-esp.img' "$4"; then exit 90; fi
          case "${4##*/}" in
            proto.root)
              test ! -e "$2/usr/i386/binary/uefi-esp.img"
              test -s "$2/usr/i386/binary/sets/SHA512"
              grep -q '^./usr/i386/binary/sets/minix-base.tgz type=file' "$4"
              grep -q '^./usr/i386/binary/sets/minix-kernel.tgz type=file' "$4"
              grep -q '^./usr/i386/binary/sets/SHA512 type=file' "$4"
              grep -q '^./etc/rc.ramdisk type=file' "$4" ;;
            proto.boot)
              test -s "$2/kernel" && test -s "$2/boot_monitor"
              grep -q '^./kernel type=file' "$4"
              grep -q '^./boot.cfg type=file' "$4"
              grep -q '^./boot_monitor type=file' "$4"
              test "$(grep -c '^./mod[0-9][0-9]_' "$4")" = 12 ;;
            *) exit 91 ;;
          esac"""
        scripts["nbmkfs.mfs"] = """case "$*" in
          '-d -x 5 -I 0 '*) truncate -s 1048576 "$6" ;;
          '-d -B 4096 -b 24832 -I 0 '*)
             test ! -e "$8"; truncate -s 101711872 "$8" ;;
          '-d -I 16384 '*)
             test "$5" != "" && grep -q '^./mod06_memory type=file.*size=101711872$' "$5"
             boot=$(dirname "$(dirname "$5")")/boot
             grep -q 'multiboot /kernel bootramdisk=1$' "$boot/boot.cfg"
             grep -q 'multiboot /kernel bootramdisk=1 ahci=yes$' "$boot/boot.cfg"
             test "$(grep -c '^load=/mod' "$boot/boot.cfg")" = 12
             test "$(find "$boot" -type f | wc -l)" = 15
             truncate -s 20480 "$4"; echo 4096 ;;
          *) exit 89 ;;
        esac"""
        scripts["nbpartition"] = """test "$1" = -m && test "$3" = 32 && test "$4" = '81:8*'
          python3 - "$2" <<'PY'
import os, struct, sys
mbr = bytearray(512)
struct.pack_into("<B3sB3sII", mbr, 446, 0x80, b"000", 0x81, b"000", 32, 8)
mbr[510:] = b"\\x55\\xaa"
if os.environ.get("BAD_MBR"): mbr[446] = 0
with open(sys.argv[1], "r+b") as f: f.write(mbr)
PY"""
        scripts["nbinstallboot"] = """test "$1" = -f && test "$2" = -m && test "$3" = i386
          test -s "$5"
          printf bootcode | dd of="$4" conv=notrunc 2>/dev/null"""
        for name, body in scripts.items():
            p = tools / name
            p.write_text("#!/bin/sh\nset -eu\n" + body + "\n")
            p.chmod(0o755)

    def invoke_builder(self):
        return subprocess.run(["bash", "releasetools/x86_usbimage.sh"],
                              cwd=self.src, env=self.env, capture_output=True,
                              text=True, timeout=30)

    def test_build_only_after_verified_sets(self):
        result = self.invoke_builder()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("100663296 bytes added", result.stdout)
        mbr = self.output.read_bytes()[:512]
        self.assertEqual(mbr[446], 0x80)
        self.assertEqual(mbr[450], 0x81)
        self.assertEqual(struct.unpack_from("<II", mbr, 454), (32, 8))

    def test_corrupted_manifest_is_rejected(self):
        self.manifest.write_text("SHA512 (minix-base.tgz) = " + "0"*128 + "\n")
        result = self.invoke_builder()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.output.exists())

    def test_missing_module_is_rejected(self):
        (self.boot / "mod12_init").unlink()
        result = self.invoke_builder()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.output.exists())

    def test_inactive_mbr_is_rejected(self):
        self.env["BAD_MBR"] = "1"
        result = self.invoke_builder()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Invalid BIOS USB image MBR", result.stderr)
        self.assertFalse(self.output.exists())

    def test_existing_output_is_not_modified(self):
        self.output.write_bytes(b"do not overwrite")
        self.assertNotEqual(self.invoke_builder().returncode, 0)
        self.assertEqual(self.output.read_bytes(), b"do not overwrite")


if __name__ == "__main__":
    unittest.main()
