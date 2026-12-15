#!/usr/bin/env python3
"""Boot a test-only ESP on a verified reference HDD, never claim login."""
import json
import pathlib
import shutil
import socket
import struct
import subprocess
import sys
import time

disk = pathlib.Path(sys.argv[1]).resolve()
out = pathlib.Path(sys.argv[2]).resolve()
esp = out / "esp.img"
# This is a disposable artifact copy verified against the reference SHA.
with disk.open("r+b") as f:
    mbr = f.read(512)
    assert mbr[510:] == b"\x55\xaa"
    assert mbr[494:510] == bytes(16), "fourth partition is not empty"
    old_size = disk.stat().st_size
    assert old_size % 512 == 0 and esp.stat().st_size % 512 == 0
    start = ((old_size // 512 + 2047) // 2048) * 2048
    for i in range(3):
        ent = mbr[446+i*16:462+i*16]
        lba, length = struct.unpack_from("<II", ent, 8)
        assert ent[4] == 0x81 and length and lba+length <= old_size//512
    size = esp.stat().st_size // 512
    assert start + size <= 0xffffffff
    f.seek(start*512)
    with esp.open("rb") as src:
        shutil.copyfileobj(src, f)
    f.seek(494)
    f.write(struct.pack("<B3sB3sII", 0, b"\xff"*3, 0xef, b"\xff"*3, start, size))
    f.seek(0)
    assert f.read(494) == mbr[:494]

fw = pathlib.Path("/usr/share/OVMF")
for suffix in ("_4M", ""):
    code = fw / ("OVMF_CODE" + suffix + ".fd")
    vars_src = fw / ("OVMF_VARS" + suffix + ".fd")
    if code.exists() and vars_src.exists():
        break
else:
    raise SystemExit("OVMF not found")
nvram = out / "vars.fd"
shutil.copyfile(vars_src, nvram)
serial = out / "serial.log"
stages = out / "stages.log"
sock = out / "qmp.sock"
args = ["qemu-system-x86_64", "-machine", "pc,accel=tcg", "-m", "512",
        "-nic", "none", "-display", "none", "-no-reboot",
        "-drive", f"if=pflash,unit=0,format=raw,readonly=on,file={code}",
        "-drive", f"if=pflash,unit=1,format=raw,file={nvram}",
        "-drive", f"file={disk},if=ide,format=raw,snapshot=on",
        "-boot", "order=c,strict=on", "-serial", f"file:{serial}",
        "-debugcon", f"file:{stages}", "-global", "isa-debugcon.iobase=0xe9",
        "-qmp", f"unix:{sock},server=on,wait=off",
        "-device", "isa-debug-exit,iobase=0xf4,iosize=0x04"]

def capture():
    try:
        with socket.socket(socket.AF_UNIX) as s:
            s.settimeout(4)
            s.connect(str(sock))
            with s.makefile("rwb", buffering=0) as f:
                json.loads(f.readline())
                def cmd(name, arguments=None):
                    req = {"execute": name}
                    if arguments is not None:
                        req["arguments"] = arguments
                    f.write((json.dumps(req)+"\n").encode())
                    while True:
                        obj = json.loads(f.readline())
                        if "return" in obj or "error" in obj:
                            return obj
                cmd("qmp_capabilities")
                cmd("screendump", {"filename": str(out/"screen.ppm")})
                regs = cmd("human-monitor-command", {"command-line": "info registers"})
                (out/"registers.txt").write_text(json.dumps(regs, indent=2))
    except (OSError, ValueError) as e:
        print("QMP diagnostics unavailable:", e)

def read(p):
    return p.read_text(errors="replace") if p.exists() else ""

with (out/"qemu.log").open("w") as log:
    p = subprocess.Popen(args, stdout=log, stderr=subprocess.STDOUT)
    success = False
    try:
        deadline = time.monotonic() + 120
        while time.monotonic() < deadline and p.poll() is None:
            if ("EK" + "m"*12 + "J") in read(stages) and "MINIX is open source software" in read(serial):
                success = True
                break
            time.sleep(.5)
        if p.poll() is None:
            capture()
    finally:
        if p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=5)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
        print("EFI stages:", read(stages))
        print("Serial output:", read(serial))
        print("QEMU exit:", p.returncode)
if not success:
    raise SystemExit("Real MINIX kernel banner not verified under UEFI")
print("Real MINIX kernel banner verified; root login not tested")
