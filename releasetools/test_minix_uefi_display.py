#!/usr/bin/env python3
"""Check MINIX login and keyboard using only the actual QEMU screen and keys."""
import argparse
import json
import os
import shutil
import stat
import struct
from pathlib import Path
import re
import socket
import subprocess
import tempfile
import time


FONT = (Path(__file__).resolve().parents[1] / "etc/fonts/cp437.fnt").read_bytes()
PPM = re.compile(rb"P6\s+(\d+)\s+(\d+)\s+255\r?\n")


def visible(path, expected, anchored=False):
    ppm = path.read_bytes()
    header = PPM.match(ppm)
    if not header:
        raise ValueError("Invalid QEMU PPM header")
    w, h = map(int, header.groups())
    pixels = memoryview(ppm)[header.end():]
    if len(pixels) != w * h * 3:
        raise ValueError("Truncated QEMU screenshot")
    if w < 640 or h < 400:
        return False

    # Read the same 8x16 grid as TTY. Ignore the last two cursor scanlines.
    glyphs = [bytes(FONT[c * 16:c * 16 + 14]) for c in expected]
    for row in range(25):
        bitrows = []
        for y in range(row * 16, row * 16 + 14):
            line = pixels[y * w * 3:y * w * 3 + 640 * 3:3]
            bits = 0
            for sample in line:
                bits = (bits << 1) | (sample >= 85)
            bitrows.append(bits.to_bytes(80, "big"))
        for col in range(1 if anchored else 81 - len(glyphs)):
            if (bitrows[2][col] == glyphs[0][2] and
                    all(bytes(line[col + off] for line in bitrows) == glyph
                        for off, glyph in enumerate(glyphs))):
                return True
    return False


def self_test():
    with tempfile.TemporaryDirectory() as work:
        path = Path(work) / "screen.ppm"
        pixels = bytearray(800 * 600 * 3)
        for i, ch in enumerate(b"login:"):
            for row, bits in enumerate(FONT[ch * 16:ch * 16 + 16]):
                for x in range(8):
                    if bits & (0x80 >> x):
                        pos = ((row + 48) * 800 + (i + 5) * 8 + x) * 3
                        pixels[pos:pos + 3] = bytes([170, 170, 170])
        path.write_bytes(b"P6\n800 600\n255\n" + pixels)
        assert visible(path, b"login:")
        assert not visible(path, b"minix#")
        assert not visible(path, b"login: root")


def replace_test_esp(disk, esp):
    """Use only the CI test file and the matching 64 MiB FAT32 payload."""
    size = 64 * 1024**2
    if disk.is_symlink() or esp.is_symlink():
        raise ValueError("ESP check requires regular CI fixture files")
    with disk.open("r+b") as dst, esp.open("rb") as src:
        dstat, estat = os.fstat(dst.fileno()), os.fstat(src.fileno())
        if (not stat.S_ISREG(dstat.st_mode) or not stat.S_ISREG(estat.st_mode) or
                dstat.st_size != 4 * 1024**3 or estat.st_size != size):
            raise ValueError("ESP check requires the disposable 4 GiB disk and 64 MiB ESP")
        mbr = dst.read(512)
        first = struct.unpack_from("<B3xB3xII", mbr, 446)
        flag, typ, start, sectors = struct.unpack_from("<B3xB3xII", mbr, 462)
        if (mbr[510:] != b"\x55\xaa" or first[:3] != (0x80, 0x81, 2048) or
                first[2] + first[3] != start or flag != 0 or typ != 0xef or
                sectors * 512 != size or start * 512 + size > dstat.st_size):
            raise ValueError("Unexpected disposable SATA partition layout")
        dst.seek(start * 512)
        for bpb in (src.read(512), dst.read(512)):
            if bpb[82:90] != b"FAT32   " or bpb[510:] != b"\x55\xaa":
                raise ValueError("Missing FAT32 ESP")
        src.seek(0)
        dst.seek(start * 512)
        shutil.copyfileobj(src, dst, 1024 * 1024)


def boot(args):
    with tempfile.TemporaryDirectory(prefix="minix-gop-") as work:
        qmp = Path(work) / "qmp"
        screen = args.logdir / "display.ppm"
        medium = [
            "-device", "qemu-xhci,id=usb",
            "-drive", f"file={args.image},format=raw,if=none,id=stick,readonly=on",
            "-device", "usb-storage,bus=usb.0,drive=stick,bootindex=1",
        ] if not args.sata else [
            "-device", "ich9-ahci,id=ahci",
            "-drive", f"file={args.image},format=raw,if=none,id=disk,snapshot=on",
            "-device", "ide-hd,bus=ahci.0,drive=disk,bootindex=1",
        ]
        args.logdir.mkdir(parents=True, exist_ok=True)
        with (args.logdir / "qemu.log").open("wb") as log, subprocess.Popen([
            "qemu-system-x86_64", "-machine", "pc,accel=tcg", "-cpu", "qemu64",
            "-m", "512" if args.sata else "3072",
            "-display", "none", "-vga", "std", "-serial", "none", "-nic", "none",
            "-no-reboot", "-qmp", f"unix:{qmp},server=on,wait=off",
            "-drive", f"if=pflash,format=raw,readonly=on,file={args.code}",
            "-drive", f"if=pflash,format=raw,file={args.variables}", *medium,
        ], stdout=log, stderr=subprocess.STDOUT) as proc:
            try:
                until = time.monotonic() + 15
                while not qmp.exists():
                    if proc.poll() is not None or time.monotonic() > until:
                        raise RuntimeError("QEMU QMP socket not available")
                    time.sleep(.1)
                with socket.socket(socket.AF_UNIX) as sock:
                    sock.settimeout(10)
                    sock.connect(str(qmp))
                    with sock.makefile("rwb", buffering=0) as stream:
                        if "QMP" not in json.loads(stream.readline()):
                            raise RuntimeError("Invalid QMP greeting")

                        def command(name, **kwargs):
                            stream.write(json.dumps({"execute": name, "arguments": kwargs}).encode() + b"\n")
                            while True:
                                reply = json.loads(stream.readline())
                                if "error" in reply:
                                    raise RuntimeError(reply["error"])
                                if "return" in reply:
                                    return

                        def wait_for(choices, seconds):
                            until = time.monotonic() + seconds
                            while time.monotonic() < until:
                                command("screendump", filename=str(screen.resolve()))
                                for pattern in choices:
                                    if visible(screen, pattern, anchored=pattern == b"# "):
                                        return pattern
                                time.sleep(1)
                            raise RuntimeError(f"Screen never showed {choices!r}")

                        def type_line(line):
                            for key in (*line, "ret"):
                                command("send-key", keys=[{"type": "qcode", "data": key}],
                                        **{"hold-time": 45})
                                time.sleep(.12)

                        command("qmp_capabilities")
                        first = wait_for((b"login:", b"minix#", b"# "), 300)
                        if first == b"login:":
                            type_line("root")
                            wait_for((b"minix#", b"# "), 30)
                        type_line("id")
                        wait_for((b"uid=0(root)",), 20)
                        print("PASS: MINIX login, QEMU keyboard, and root id output on the EFI display")
            finally:
                if proc.poll() is None:
                    proc.kill()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--sata", action="store_true")
    parser.add_argument("--replace-test-esp", type=Path)
    for field in ("image", "code", "variables", "logdir"):
        parser.add_argument(field, type=Path, nargs="?")
    args = parser.parse_args()
    if args.self_test:
        self_test()
    elif all((args.image, args.code, args.variables, args.logdir)):
        if args.replace_test_esp:
            if not args.sata:
                parser.error("--replace-test-esp requires --sata")
            replace_test_esp(args.image, args.replace_test_esp)
        boot(args)
    else:
        parser.error("supply image, code, variables and logdir")


if __name__ == "__main__":
    main()
