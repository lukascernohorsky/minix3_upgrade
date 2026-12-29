#!/usr/bin/env python3
"""Exercise the actual USB packager with small stand-ins for the build tools."""
import hashlib
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest

from prepare_esp import PAYLOAD


REPO = Path(__file__).resolve().parent.parent

# Keep the real image helper, shell control flow, EFI staging and MBR writer.
TOOLS = {
    "nbpax": """case "$1" in
      -rnz) mkdir -p etc/mtree usr/bin
            touch etc/mtree/set.base etc/master.passwd
            printf '#!/bin/sh\nexit 0\n' > usr/bin/MAKEDEV
            chmod +x usr/bin/MAKEDEV ;;
      -zvf) echo 'a b c d 1024' ;;
      *) exit 88 ;;
      esac""",
    "nbpwd_mkdb": ":",
    "nbawk": 'exec awk "$@"',
    "nbcksum": '''test "$1" = -a && test "$2" = sha512
        shift 2
        exec sha512sum --tag "$@"''',
    "nbmtree": "cat",
    "nbtoproto": 'cat > "$4"; grep -F "./usr/i386/binary/uefi-esp.img type=file" "$4" >/dev/null; cp "$2/usr/i386/binary/uefi-esp.img" "$FIXTURE_PACKAGED_ESP"',
    "nbmkfs.mfs": """case "$*" in
      '-d -x 5 -I 0 '*) truncate -s 1048576 "$6" ;;
      '-d -B 4096 -b 24832 -I 0 '*)
          test ! -e "$8"
          truncate -s 101711872 "$8" ;;
      *) exit 89 ;;
    esac""",
    "i586-elf32-minix-objcopy": 'cp "$4" "$5"',
    "i586-elf32-minix-clang": 'cp "$8" "$6"',
    "xorriso": '''for out do :; done
        truncate -s 67108864 "$out"
        printf I | dd of="$out" bs=1 seek=67108863 conv=notrunc 2>/dev/null''',
}


class PackagerTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.src = root / "src"
        self.src.mkdir()
        self.iso = root / "original.iso"
        self.iso.write_bytes(b"fixture")
        self.output = root / "usb.img"
        self.sidecar = root / "usb-installed-esp.img"
        self.packaged = root / "root-member.img"
        self.tools = root / "tools"
        self.tools.mkdir()
        self.env = {**os.environ, "PATH": f"{self.tools}:{os.environ['PATH']}",
                    "CREATE_IMAGE_ONLY": "0", "BUILDSH": "./must-not-build",
                    "RELEASE_VERSION": "test", "TMPDIR": tmp.name,
                    "MINIX_TEST_INSTALLED_ESP": str(self.sidecar),
                    "FIXTURE_PACKAGED_ESP": str(self.packaged)}
        self.env.pop("MINIX_EFI_CONSOLE", None)
        (self.src / "must-not-build").write_text("echo unexpected source build >&2; exit 97\n")
        self.obj = root / "obj.i386"
        self.obj.mkdir()
        for rel in (
            "releasetools/build_minix_uefi_usb.sh", "releasetools/image.defaults",
            "releasetools/image.functions", "releasetools/prepare_esp.py",
            "releasetools/release/cd/etc/issue", "releasetools/release/cd/README.TXT",
            "minix/drivers/storage/ramdisk/rc",
        ):
            target = self.src / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(REPO / rel, target)
        for name, body in TOOLS.items():
            self.executable(self.tools / name, "#!/bin/sh\nset -eu\n" + body + "\n")

    @staticmethod
    def executable(path, text):
        path.write_text(text)
        path.chmod(0o755)

    def invoke_builder(self):
        return subprocess.run(
            ["bash", "releasetools/build_minix_uefi_usb.sh", str(self.iso),
             str(self.output), str(self.tools)], cwd=self.src, env=self.env,
            capture_output=True, text=True, timeout=30)

    def test_requires_existing_release(self):
        result = self.invoke_builder()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("doesn't appear to have been built", result.stdout)
        self.assertNotIn("unbound variable", result.stderr)
        self.assertNotIn("unexpected source build", result.stderr)
        self.assertFalse(self.output.exists())

    def test_packages_prebuilt_release_without_rebuilding(self):
        boot = self.obj / "destdir.i386/boot/minix/.temp"
        boot.mkdir(parents=True)
        for name in PAYLOAD:
            (boot / name).write_bytes(b"boot fixture")
        sets = self.obj / "releasedir/i386/binary/sets"
        sets.mkdir(parents=True)
        payload = b"fixture set archive"
        (sets / "minix-base.tgz").write_bytes(payload)
        (sets / "MD5").write_text("fixture")
        manifest = sets / "SHA512"
        expected = f"SHA512 (minix-base.tgz) = {hashlib.sha512(payload).hexdigest()}\n"
        manifest.write_text(expected)

        loader = self.src / "releasetools/build_minix_efi.sh"
        loader.write_text("""exec python3 - "$1" "$2" <<'PYEFI'
import os, struct, sys
assert os.environ["MINIX_EFI_CONSOLE"] in ("auto", "display", "serial")
assert sys.argv[2] in ("installed", "usb")
data = bytearray(224)
data[:2] = b"MZ"
struct.pack_into("<I", data, 60, 64)
data[64:68] = b"PE\\0\\0"
struct.pack_into("<H", data, 68, 0x8664)
struct.pack_into("<H", data, 84, 128)
struct.pack_into("<H", data, 88, 0x20b)
struct.pack_into("<H", data, 156, 10)
with open(sys.argv[1], "wb") as f:
    f.write(data)
PYEFI
""")
        self.executable(self.tools / "nbmakefs", """#!/usr/bin/env python3
from pathlib import Path
import os, struct, sys
mode = sys.argv[6]
payload = Path(sys.argv[8]) / "boot/minix_default/mod06_memory"
if mode == "F=32,c=1":
    assert sys.argv[4] == "67108864"
    assert payload.read_bytes() == b"boot fixture"
    Path(sys.argv[7]).touch()
    with Path(sys.argv[7]).open("r+b") as f:
        f.truncate(67108864)
        f.seek(67108863)
        f.write(b"A" if os.environ["MINIX_EFI_CONSOLE"] == "auto" else b"D")
    marker = Path(sys.argv[8]).parent / "installed-built"
    marker.touch()
    sys.exit(0)
assert sys.argv[1:7] == ["-t", "msdos", "-s", sys.argv[4], "-o", "F=32,c=8,hidden_sectors=2048"]
assert (Path(sys.argv[7]).parent / "installed-built").exists() == (os.environ["MINIX_EFI_CONSOLE"] != "serial")
assert payload.stat().st_size == 101711872
data = bytearray(512)
struct.pack_into("<I", data, 28, 2048)
data[82:90] = b"FAT32   "
data[510:] = b"\\x55\\xaa"
with open(sys.argv[7], "wb") as f:
    f.write(data)
    f.truncate(4096)
""")
        manifest.write_text("SHA512 (minix-base.tgz) = " + "0" * 128 + "\n")
        result = self.invoke_builder()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Bundled installation sets do not match", result.stderr)
        self.assertFalse(self.output.exists())
        manifest.write_text(expected)
        result = self.invoke_builder()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("Going to build Minix", result.stdout)
        self.assertIn("100663296 bytes added for reinstall scratch", result.stdout)
        with self.output.open("rb") as f:
            mbr = f.read(512)
            self.assertEqual(mbr[510:], b"\x55\xaa")
            self.assertEqual(mbr[450], 0xEF)
            self.assertEqual(struct.unpack_from("<II", mbr, 454), (2048, 8))
            f.seek(2048 * 512 + 82)
            self.assertEqual(f.read(8), b"FAT32   ")

        # Distinct profile sources must survive packaging as the exact
        # RAM-root member, not the independently mastered ISO payload.
        self.assertEqual(self.sidecar.stat().st_size, 67108864)
        self.assertEqual(self.sidecar.read_bytes(), self.packaged.read_bytes())
        with self.sidecar.open("rb") as f:
            f.seek(-1, os.SEEK_END)
            self.assertEqual(f.read(), b"A")

        for profile, marker in (("display", b"D"), ("serial", b"I")):
            with self.subTest(profile=profile):
                self.output.unlink()
                self.sidecar.unlink()
                self.env["MINIX_EFI_CONSOLE"] = profile
                result = self.invoke_builder()
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(self.sidecar.read_bytes(), self.packaged.read_bytes())
                with self.sidecar.open("rb") as f:
                    f.seek(-1, os.SEEK_END)
                    self.assertEqual(f.read(), marker)

        # An existing sidecar is never accepted as a fresh build artifact.
        self.output.unlink()
        result = self.invoke_builder()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.output.exists())
        with self.sidecar.open("rb") as f:
            f.seek(-1, os.SEEK_END)
            self.assertEqual(f.read(), b"I")


if __name__ == "__main__":
    unittest.main()
