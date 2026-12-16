#!/usr/bin/env python3
"""Native BIOS HDD/ISO QEMU tests."""
import json, os, pathlib, re, secrets, socket, subprocess, sys, time
from test_minix_accounts import AccountConversation, account_checks
from concurrent.futures import ThreadPoolExecutor

out = pathlib.Path(os.environ["RUNNER_TEMP"]) / "minix-results"
moddir = pathlib.Path("../obj.i386/destdir.i386/boot/minix/.temp").resolve()
if not moddir.is_dir():
    moddir = pathlib.Path(".ci-boot-modules").resolve()
modules = ["mod01_ds", "mod02_rs", "mod03_pm", "mod04_sched",
           "mod05_vfs", "mod06_memory", "mod07_tty", "mod08_mib",
           "mod09_vm", "mod10_pfs", "mod11_mfs", "mod12_init"]
media = [
    ("hdd", "minix_x86.img",
     ["-drive", "file=minix_x86.img,format=raw,if=ide"], "c",
     "rootdevname=c0d0p0"),
    ("iso", "minix_x86.iso", ["-cdrom", "minix_x86.iso"], "d",
     "bootcd=1 cdproberoot=1"),
]

def vga_screen(raw, start, cursor, cols=80, rows=25):
    """Decode only the active VGA viewport and the row before its cursor."""
    if len(raw) != 32768 or not (1 <= cols <= 160 and 1 <= rows <= 100):
        raise ValueError("Invalid VGA text geometry")
    cells = len(raw) // 2
    chars = []
    for i in range(cols * rows):
        c = raw[2 * ((start + i) % cells)]
        chars.append(chr(c) if 32 <= c < 127 else " ")
    lines = ["".join(chars[i:i+cols]) for i in range(0, len(chars), cols)]
    offset = (cursor - start) % cells
    current = (lines[offset // cols][:offset % cols]
               if offset < cols * rows else "")
    return "\n".join(line.rstrip() for line in lines), current

def login_prompt(line):
    return bool(re.fullmatch(r"(?:[A-Za-z0-9_.-]+[ \t]+)?login:[ \t]*",
                             line, re.IGNORECASE))

def shell_prompt(line):
    return bool(re.fullmatch(r"(?:minix)?#[ \t]*", line))

def port_read(hmp, port):
    result = hmp(f"i /b 0x{port:x}")
    m = re.fullmatch(r"portb\[0x[0-9a-fA-F]+\]\s*=\s*0x([0-9a-fA-F]{1,2})\s*", result)
    if not m:
        raise RuntimeError("Unexpected QEMU I/O response: " + result)
    return int(m.group(1), 16)

def active_console(cmd, raw):
    def hmp(command):
        return cmd("human-monitor-command", {"command-line": command})

    # Freeze the guest for a consistent CRTC/VRAM snapshot. Restore the
    # index latch before resuming so guest VGA register writes are unaffected.
    if not cmd("query-status").get("running"):
        raise RuntimeError("QEMU stopped before VGA snapshot")
    cmd("stop")
    try:
        # VGA Misc Output bit 0 selects color versus monochrome CRTC.
        if not (port_read(hmp, 0x3cc) & 1):
            return "", ""
        index = port_read(hmp, 0x3d4)
        def reg(n):
            result = hmp(f"o /b 0x3d4 0x{n:x}")
            if result.strip():
                raise RuntimeError("QEMU CRTC write: " + result)
            return port_read(hmp, 0x3d5)
        try:
            cols = reg(0x01) + 1
            overflow = reg(0x07)
            height = reg(0x12) | ((overflow & 2) << 7) | ((overflow & 64) << 3)
            scanlines = (reg(0x09) & 31) + 1
            start = (reg(0x0c) << 8) | reg(0x0d)
            cursor = (reg(0x0e) << 8) | reg(0x0f)
        finally:
            result = hmp(f"o /b 0x3d4 0x{index:x}")
            if result.strip():
                raise RuntimeError("QEMU CRTC restore: " + result)
        # MINIX and its BIOS loader use the standard color 80-column
        # text console. Ignore unsupported modes during boot.
        rows = (height + 1) // scanlines
        if cols != 80 or not 1 <= rows <= 60:
            return "", ""
        cmd("pmemsave", {"val": 0xb8000, "size": 32768, "filename": str(raw)})
        return vga_screen(raw.read_bytes(), start, cursor, cols, rows)
    finally:
        cmd("cont")

def command_checks(nonce):
    # Markers are unique per boot; the command echo cannot equal an
    # entire marker line. Require successful commands AND real output.
    return [
        (f"echo {nonce}-$(id -u)", f"{nonce}-0", None),
        (f"uname -a && echo {nonce}-u", f"{nonce}-u", r"^minix[ \t]+"),
        (f"pwd && echo {nonce}-p", f"{nonce}-p", r"^/[^ \t]*$"),
        (f"test -r /etc/passwd && echo {nonce}-r", f"{nonce}-r", None),
    ]

def command_verified(screen, current, check):
    _, marker, output = check
    if not shell_prompt(current):
        return False
    lines = screen.splitlines()
    if marker not in lines:
        return False
    if output is None:
        return True
    # The output must appear before this command's unique marker.
    return bool(re.search(output, "\n".join(lines[:lines.index(marker)]),
                          re.MULTILINE | re.IGNORECASE))

def startup_error(s):
    # Match definitive errors, not an explicitly recoverable RTC warning.
    return re.search(
        r"ERROR: ABORTING BOOT[^\r\n]*|MINIX startup failure:[^\r\n]*|"
        r"MINIX boot:(?! RTC initialization failed; using fallback date)[^\r\n]*|"
        r"PM: coredump signal[^\r\n]*|VM: pagefault: SIGSEGV[^\r\n]*|"
        r"minixrc exited with code [1-9][0-9]*",
        s)

def kernel_started(s):
    return bool(re.search(r"MINIX 3\.[0-9]|Started VFS:|Multiuser startup in progress", s))

def kernel_registers(registers):
    # The MINIX linker script maps the running kernel at 0xf0400000.
    # A stale bootloader screen is not proof of a pre-kernel hang.
    pc = re.search(r"\bEIP=([0-9a-fA-F]+)", registers)
    cr0 = re.search(r"\bCR0=([0-9a-fA-F]+)", registers)
    return bool(pc and cr0 and
                0xf0400000 <= int(pc.group(1), 16) < 0xf1000000 and
                (int(cr0.group(1), 16) & 0x80000001) == 0x80000001)

def direct_retry(status):
    # Retry only a timeout before the kernel starts. Guest errors,
    # authentication errors and QMP/host failures need no second boot.
    return (not status["login"] and
            status.get("failure_kind") == "pre-kernel-timeout")

# Exercise the positive and negative verdict paths before launching QEMU.
def sample_vga(start, lines, cursor_row, cursor_col):
    raw = bytearray(b" \x07" * 16384)
    for row, line in enumerate(lines):
        for col, c in enumerate(line.encode("ascii")):
            raw[2 * ((start + row * 80 + col) % 16384)] = c
    return raw, start, (start + cursor_row * 80 + cursor_col) % 16384

assert login_prompt("minix login: ")
assert login_prompt("login:")
assert not login_prompt("login: failed")
assert not login_prompt('Type "root" at the login prompt, and hit enter.')
assert not login_prompt("login: root")
assert shell_prompt("# ")
assert shell_prompt("minix#")
assert shell_prompt("minix# ")
assert not shell_prompt("user$ ")
assert not shell_prompt("text minix#")
assert not shell_prompt("minix# echo")
raw, start, cursor = sample_vga(16300, ["old login:", "minix# "], 1, 7)
screen, current = vga_screen(raw, start, cursor)
assert shell_prompt(current) and not login_prompt(current)
assert "old login:" in screen
raw, start, cursor = sample_vga(4000, ["login: "], 0, 7)
raw[:12] = b"m\x07i\x07n\x07i\x07x\x07#\x07"
screen, current = vga_screen(raw, start, cursor)
assert login_prompt(current) and "minix#" not in screen
assert vga_screen(raw, start, 0)[1] == ""
checks = command_checks("m12345678")
assert not command_verified("minix# echo m12345678-$(id -u)", "minix#", checks[0])
assert not command_verified("m12345678-100", "minix#", checks[0])
assert not command_verified("m12345678-0", "login:", checks[0])
assert command_verified("m12345678-0\nminix#", "minix#", checks[0])
assert not command_verified("m12345678-u\nminix#", "minix#", checks[1])
assert command_verified("Minix minix 3.4.0 i386\nm12345678-u\nminix#", "minix#", checks[1])
assert command_verified("/root\nm12345678-p\nminix#", "minix#", checks[2])
assert command_verified("m12345678-r\nminix#", "minix#", checks[3])
assert not command_verified("m87654321-0", "minix#", checks[0])

assert startup_error("Starting daemons: update cron.\nERROR: ABORTING BOOT (sending SIGTERM to parent)!")
assert startup_error("MINIX startup failure: /usr/etc/rc start exited 2")
assert startup_error("PM: coredump signal 11")
assert startup_error("VM: pagefault: SIGSEGV")
assert startup_error("MINIX boot: cannot initialize login accounting")
assert not startup_error("MINIX boot: RTC initialization failed; using fallback date")
assert not startup_error("Starting daemons: update cron.")
assert kernel_started("MINIX 3.4.0. Copyright")
assert not kernel_started("Start MINIX 3")
assert kernel_registers("EIP=f041fa81 CR0=80010011")
assert not kernel_registers("EIP=00007c00 CR0=00000011")
assert not kernel_registers("EIP=f041fa81 CR0=00000011")
assert not kernel_registers("")
assert direct_retry({"login": False, "failure_kind": "pre-kernel-timeout"})
for kind in ("guest-startup", "guest-timeout", "authentication", "host-error"):
    assert not direct_retry({"login": False, "failure_kind": kind})
assert not direct_retry({"login": True, "failure_kind": "pre-kernel-timeout"})

def boot(label, extra):
    sockpath = out / (label + ".sock")
    serial = out / (label + "-serial.log")
    raw = out / (label + "-vga.bin")
    console = out / (label + "-console.txt")
    status = {"login": False, "prompt": False, "reason": "boot deadline exceeded"}
    phase = "boot"
    phase_deadline = None
    nonce = "m" + secrets.token_hex(4)
    checks = command_checks(nonce)
    # The installation CD is read-only. Exercise account mutations
    # only on snapshot-backed HDDs, including diagnostic direct boot.
    if label.startswith("hdd"):
        checks.extend(account_checks(nonce))
    check_index = 0
    interaction = AccountConversation(checks[check_index])
    completed_checks = []
    seen_kernel = False
    # CD initialization may have to wait for the real random driver.
    deadline = 420 if label.startswith("iso") else 180
    proc = None
    with (out / (label + "-qemu.log")).open("w") as log:
        try:
            proc = subprocess.Popen([
                "qemu-system-i386", "-accel", "tcg", "-m", "512",
                "-display", "none", "-nic", "none", "-snapshot",
                "-no-reboot", "-serial", "file:" + str(serial),
                "-d", "cpu_reset", "-D", str(out / (label + "-cpu-reset.log")),
                "-qmp", "unix:" + str(sockpath) + ",server=on,wait=off",
            ] + extra, stdout=log, stderr=subprocess.STDOUT)
            for _ in range(100):
                if sockpath.exists():
                    break
                if proc.poll() is not None:
                    raise RuntimeError("QEMU exited early: " + str(proc.returncode))
                time.sleep(.1)
            with socket.socket(socket.AF_UNIX) as s:
                s.settimeout(10)
                s.connect(str(sockpath))
                with s.makefile("rwb", buffering=0) as f:
                    greeting = json.loads(f.readline())
                    if "QMP" not in greeting:
                        raise RuntimeError("Invalid QMP greeting")

                    def cmd(name, args=None):
                        req = {"execute": name}
                        if args is not None:
                            req["arguments"] = args
                        f.write((json.dumps(req) + "\n").encode())
                        while True:
                            line = f.readline()
                            if not line:
                                raise RuntimeError("QMP closed")
                            msg = json.loads(line)
                            if "error" in msg:
                                raise RuntimeError(str(msg["error"]))
                            if "return" in msg:
                                return msg["return"]

                    def type_console(value):
                        specials = {" ": ("spc",), "\n": ("ret",),
                                    "-": ("minus",), "$": ("shift", "4"),
                                    "(": ("shift", "9"), ")": ("shift", "0"),
                                    "&": ("shift", "7"), "/": ("slash",),
                                    "=": ("equal",), "!": ("shift", "1"),
                                    "'": ("apostrophe",), '"': ("shift", "apostrophe"),
                                    "|": ("shift", "backslash"), ".": ("dot",),
                                    ":": ("shift", "semicolon"), "*": ("shift", "8"),
                                    "^": ("shift", "6")}
                        for ch in value:
                            if ch.isascii() and ch.isupper():
                                keys = ("shift", ch.lower())
                            elif ch in specials:
                                keys = specials[ch]
                            elif ch.isascii() and ch.isalnum():
                                keys = (ch,)
                            else:
                                raise ValueError("Unsupported console key: " + repr(ch))
                            cmd("send-key", {
                                "keys": [{"type": "qcode", "data": k}
                                         for k in keys],
                                "hold-time": 50,
                            })
                            time.sleep(.12)

                    cmd("qmp_capabilities")
                    start = time.monotonic()
                    next_capture = 0
                    captures = (10, 30, 60, 120, 180, 300, 420)
                    while True:
                        if proc.poll() is not None:
                            raise RuntimeError("QEMU exited: " + str(proc.returncode))
                        elapsed = time.monotonic() - start
                        screen, current = active_console(cmd, raw)
                        console.write_text(screen + "\n")
                        (out / (label + "-cursor.txt")).write_text(current + "\n")
                        serial_text = (serial.read_text(errors="replace")
                                       if serial.exists() else "")
                        matched = login_prompt(current)
                        guest_output = screen + "\n" + serial_text
                        seen_kernel = seen_kernel or kernel_started(guest_output)
                        fatal = startup_error(guest_output)
                        vm_status = cmd("query-status")
                        if not vm_status.get("running"):
                            raise RuntimeError("QEMU stopped: " + str(vm_status))
                        verified = (phase == "command" and
                                    command_verified(screen, current, checks[check_index]))
                        expired = (elapsed >= deadline if phase == "boot" else
                                   elapsed >= phase_deadline)
                        if fatal or verified or (phase == "boot" and matched) or expired or (
                                next_capture < len(captures) and
                                elapsed >= captures[next_capture]):
                            cmd("screendump", {"filename": str(
                                out / (label + "-" + str(int(elapsed)) + ".ppm"))})
                            if next_capture < len(captures):
                                next_capture += 1
                            if phase == "boot":
                                regs = cmd("human-monitor-command",
                                           {"command-line": "info registers"})
                                (out / (label + "-registers-" + str(int(elapsed)) + ".txt")).write_text(regs)
                                seen_kernel = seen_kernel or kernel_registers(regs)
                        if fatal:
                            status = {"login": False, "prompt": phase != "boot",
                                      "reason": "guest startup error: " + fatal.group(0).strip(),
                                      "failure_kind": "guest-startup",
                                      "seconds": round(elapsed, 1)}
                            try:
                                registers = cmd("human-monitor-command",
                                                {"command-line": "info registers"})
                                (out / (label + "-registers.txt")).write_text(registers)
                            except (OSError, RuntimeError, ValueError):
                                pass  # Preserve the original guest failure.
                            break
                        if verified:
                            completed_checks.append(checks[check_index][0])
                            check_index += 1
                            if check_index == len(checks):
                                status = {"login": True, "prompt": True,
                                          "reason": "root authenticated; UID 0 and all shell checks passed",
                                          "seconds": round(elapsed, 1)}
                                break
                            interaction = AccountConversation(checks[check_index])
                            type_console(checks[check_index][0] + "\n")
                            phase_deadline = time.monotonic() - start + 60
                            continue
                        if phase == "command" and not expired:
                            reply = interaction.reply(screen, current)
                            if reply is not None:
                                type_console(reply + "\n")
                                phase_deadline = time.monotonic() - start + 60
                                continue
                        if expired:
                            registers = cmd("human-monitor-command",
                                            {"command-line": "info registers"})
                            (out / (label + "-registers.txt")).write_text(registers)
                            seen_kernel = seen_kernel or kernel_registers(registers)
                            for command, suffix in (("info pic", "pic"), ("info irq", "irq")):
                                try:
                                    details = cmd("human-monitor-command", {"command-line": command})
                                    (out / (label + "-" + suffix + ".txt")).write_text(details)
                                except (OSError, RuntimeError, ValueError):
                                    pass
                            status = {"login": False, "prompt": phase != "boot",
                                      "reason": ("boot deadline exceeded" if phase == "boot"
                                                 else "console login/command deadline: " + phase),
                                      "failure_kind": ("authentication" if phase != "boot"
                                                       else "guest-timeout" if seen_kernel
                                                       else "pre-kernel-timeout"),
                                      "seconds": round(elapsed, 1)}
                            break
                        if phase == "boot" and matched:
                            type_console("root\n")
                            phase = "authenticate"
                            phase_deadline = time.monotonic() - start + 60
                        elif phase == "authenticate" and shell_prompt(current):
                            type_console(checks[0][0] + "\n")
                            phase = "command"
                            phase_deadline = time.monotonic() - start + 60
                        time.sleep(5 if phase == "boot" else 1)
        except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as exc:
            status = {"login": False, "prompt": phase != "boot", "reason": str(exc),
                      "failure_kind": "host-error"}
        finally:
            if proc is not None and proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
            if sockpath.exists():
                sockpath.unlink()
    status["completed_checks"] = completed_checks
    print(label + ": " + json.dumps(status), flush=True)
    if not status["login"]:
        report = [label + " failure diagnostics:"]
        for p in (console, out / (label + "-cursor.txt"), serial, out / (label + "-registers.txt")):
            if p.exists():
                report.append(str(p.name) + ":\n" + p.read_text(errors="replace")[-6000:])
        print("\n".join(report), flush=True)
    return status

def test_medium(item):
    label, image, extra, order, args = item
    result = {}
    if not pathlib.Path(image).is_file():
        return {label: {"login": False, "reason": "image missing"}}
    result[label] = boot(label, extra + ["-boot", order])
    # Direct boot is diagnostic only and never satisfies native boot.
    if direct_retry(result[label]):
        files = [moddir / "kernel"] + [moddir / m for m in modules]
        if all(p.is_file() for p in files):
            result[label + "-direct"] = boot(
                label + "-direct", extra + ["-kernel", str(files[0]),
                "-append", args, "-initrd", ",".join(str(p) for p in files[1:])])
        else:
            result[label + "-direct"] = {
                "login": False, "reason": "kernel or boot modules missing"}
    return result

results = {}
with ThreadPoolExecutor(max_workers=max(1, min(2, int(os.environ.get("MINIX_BOOT_JOBS", os.environ.get("JOBS", "1")))))) as executor:
    for result in executor.map(test_medium, media):
        results.update(result)

(out / "boot-status.json").write_text(json.dumps(results, indent=2) + "\n")
with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
    summary.write("### MINIX runtime boot checks\n\n")
    for label, result in results.items():
        summary.write("- " + label + ": " + ("PASS" if result["login"] else "FAIL")
                      + " (" + result["reason"].replace("\n", " ") + ")\n")
if not all(results[label]["login"] for label, *_ in media):
    raise SystemExit("Native BIOS boot did not authenticate and execute a root shell command on both images")
