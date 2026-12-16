#!/usr/bin/env python3
"""Boot a test-only ESP and verify root authentication over serial."""
import json
import os
import re
import secrets
import selectors
import pathlib
import shutil
import socket
import struct
import subprocess
import sys
import time

disk = pathlib.Path(sys.argv[1]).resolve()
out = pathlib.Path(sys.argv[2]).resolve()
kernel = pathlib.Path(sys.argv[3]).resolve()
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
kernel_serial = out / "kernel-serial.log"
stages = out / "stages.log"
sock = out / "qmp.sock"
args = ["qemu-system-x86_64", "-machine", "pc,accel=tcg", "-m", "512",
        "-nic", "none", "-display", "none", "-no-reboot",
        "-drive", f"if=pflash,unit=0,format=raw,readonly=on,file={code}",
        "-drive", f"if=pflash,unit=1,format=raw,file={nvram}",
        "-drive", f"file={disk},if=ide,format=raw,snapshot=on",
        "-boot", "order=c,strict=on", "-serial", f"file:{kernel_serial}",
        "-serial", "stdio", "-monitor", "none",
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
                print("Registers:", regs)
                for name in ("pic", "lapic", "irq"):
                    info = cmd("human-monitor-command", {"command-line": "info " + name})
                    (out/(name+".txt")).write_text(json.dumps(info, indent=2))
                    print(name + ":", info)
                symbols = subprocess.run(["nm", "-an", str(kernel)],
                                         capture_output=True, text=True)
                probe = re.search(r"(?m)^([0-9a-fA-F]+)\s+\w\s+probe_ticks$", symbols.stdout)
                if probe:
                    sample = cmd("human-monitor-command",
                                 {"command-line": "x /1wx 0x" + probe.group(1)})
                    (out/"pit-probe.txt").write_text(json.dumps(sample, indent=2))
                    print("PIT probe_ticks:", sample)
                pc = re.search(r"\bEIP=([0-9a-fA-F]+)", regs.get("return", ""))
                if pc:
                    address = int(pc.group(1), 16)
                    with (out/"kernel-pc.txt").open("w") as trace:
                        for argv in (["addr2line", "-f", "-C", "-e", str(kernel), hex(address)],
                                     ["objdump", "-d", "--start-address="+hex(max(0, address-32)),
                                      "--stop-address="+hex(address+32), str(kernel)]):
                            result = subprocess.run(argv, capture_output=True, text=True)
                            trace.write(result.stdout + result.stderr)
                    print("Kernel PC:", (out/"kernel-pc.txt").read_text())
    except (OSError, ValueError) as e:
        print("QMP diagnostics unavailable:", e)

def read(p):
    return p.read_text(errors="replace") if p.exists() else ""

# COM1 is reserved for kernel debug, COM2 (tty01) is the user console.
# Serial console is redirected to tty01 via boot args. /dev/console
# is mapped to that line by MINIX TTY, and the reference /etc/ttys
# already runs getty on console. No filesystem modifications needed.
ansi = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
def lines_of(data):
    clean = ansi.sub("", data.decode("ascii", "replace"))
    clean = clean.replace("\r\n", "\n").replace("\r", "\n")
    return [s.strip(" \t") for s in clean.split("\n")]

def login_prompt(s):
    return bool(re.fullmatch(r"(?:[A-Za-z0-9_.-]+[ \t]+)?login:", s,
                             re.IGNORECASE))

def shell_prompt(s):
    return bool(re.fullmatch(r"(?:minix)?#", s))

def check_output(data, marker, pattern):
    lines = lines_of(data)
    if not shell_prompt(lines[-1]) or marker not in lines[:-1]:
        return False
    if pattern is None:
        return True
    before = lines[:lines.index(marker)]
    return any(re.search(pattern, line, re.IGNORECASE) for line in before)

assert login_prompt("minix login:") and not login_prompt("login: root")
assert shell_prompt("minix#") and not shell_prompt("minix# echo x")
assert not check_output(b"minix# echo nonce-0\r\nminix# ", "nonce-0", None)
assert not check_output(b"nonce-0\r\nlogin: ", "nonce-0", None)
assert check_output(b"\r\nnonce-0\r\nminix# ", "nonce-0", None)
assert not check_output(b"nonce-u\r\nminix# ", "nonce-u", r"^minix[ \t]+")
assert check_output(b"Minix minix 3.4.0 i386\r\nnonce-u\r\nminix# ",
                    "nonce-u", r"^minix[ \t]+")

fatal = re.compile(
    r"ERROR: ABORTING BOOT|MINIX startup failure:|"
    r"MINIX boot:(?! RTC initialization failed; using fallback date)|"
    r"PM: coredump signal|VM: pagefault: SIGSEGV|"
    r"core system service died|kernel panic:|"
    r"minixrc exited with code [1-9][0-9]*",
    re.IGNORECASE)
nonce = "m" + secrets.token_hex(5)
checks = [
    (f"echo {nonce}-$(id -u)", f"{nonce}-0", None),
    (f"uname -a && echo {nonce}-u", f"{nonce}-u", r"^minix[ \t]+"),
    (f"pwd && echo {nonce}-p", f"{nonce}-p", r"^/[^ \t]*$"),
    (f"test -r /etc/passwd && echo {nonce}-r", f"{nonce}-r", None),
]
status = {"kernel": False, "login_prompt": False, "root_prompt": False,
          "authenticated": False, "commands": [], "failure": None}
phase = "boot"
index = 0
data = bytearray()
response_start = 0
with (out/"qemu.log").open("w") as log, serial.open("wb") as serial_log:
    p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=log, bufsize=0)
    try:
        def send(s):
            p.stdin.write((s + "\r").encode("ascii"))
            p.stdin.flush()

        with selectors.DefaultSelector() as sel:
            sel.register(p.stdout, selectors.EVENT_READ)
            deadline = time.monotonic() + 180
            while time.monotonic() < deadline and p.poll() is None:
                for key, _ in sel.select(.25):
                    chunk = os.read(key.fd, 65536)
                    if not chunk:
                        sel.unregister(key.fileobj)
                        break
                    serial_log.write(chunk)
                    serial_log.flush()
                    data.extend(chunk)
                if len(data) > 4 * 1024 * 1024:
                    raise RuntimeError("excessive serial output")
                text = read(kernel_serial) + "\n" + data.decode("ascii", "replace")
                status["kernel"] = (("EK" + "m"*12 + "J") in read(stages)
                                    and "MINIX is open source software" in text)
                if fatal.search(text):
                    status["failure"] = fatal.search(text).group(0)
                    break
                current = lines_of(data)[-1]
                if phase == "boot" and status["kernel"] and login_prompt(current):
                    status["login_prompt"] = True
                    send("root")
                    phase = "auth"
                    deadline = time.monotonic() + 30
                elif phase == "auth":
                    if shell_prompt(current):
                        status["root_prompt"] = True
                        response_start = len(data)
                        send(checks[index][0])
                        phase = "commands"
                        deadline = time.monotonic() + 30
                    elif current.lower() == "password:":
                        # Reference root account should not require a password.
                        status["failure"] = "unexpected root password prompt"
                        break
                elif phase == "commands":
                    command, marker, pattern = checks[index]
                    if check_output(data[response_start:], marker, pattern):
                        status["commands"].append(command)
                        index += 1
                        if index == len(checks):
                            status["authenticated"] = True
                            break
                        response_start = len(data)
                        send(checks[index][0])
                        deadline = time.monotonic() + 30
        if not status["authenticated"] and status["failure"] is None:
            error = fatal.search(read(kernel_serial) + "\n" + read(serial))
            status["failure"] = error.group(0) if error else f"{phase}: timeout or QEMU exit ({p.poll()})"
    except (OSError, RuntimeError) as e:
        status["failure"] = str(e)
    finally:
        if p.poll() is None:
            capture()
            p.terminate()
            try:
                p.wait(timeout=5)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
        print("EFI stages:", read(stages))
        print("Kernel serial:", read(kernel_serial))
        print("Console serial:", read(serial))
        # Decode service stacks against the exact newly built modules.
        for line in read(kernel_serial).splitlines():
            match = re.match(r"^\s*(tty|rs)\s+\d+\s+((?:0x[0-9a-fA-F]+\s*)+)$", line)
            if match:
                module = kernel.parent / {"tty": "mod07_tty", "rs": "mod02_rs"}[match.group(1)]
                addresses = match.group(2).split()
                result = subprocess.run(["addr2line", "-f", "-C", "-e", str(module)] + addresses,
                                        capture_output=True, text=True)
                print("Service stack:", match.group(1), result.stdout, result.stderr)
        print("QEMU exit:", p.returncode)
        (out/"boot-status.txt").write_text(json.dumps(status, indent=2))
        print("Boot status:", json.dumps(status, indent=2))
if not status["authenticated"]:
    raise SystemExit("Real MINIX UEFI root login not verified")
print("Real MINIX kernel, root login and four shell checks verified under UEFI")
