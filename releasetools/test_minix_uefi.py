#!/usr/bin/env python3
"""Boot the actual HDD through x64 OVMF; never use QEMU -kernel."""
import json
import os
from pathlib import Path
import re
import secrets
import socket
import subprocess
import sys
import time

from test_minix_accounts import AccountConversation, account_checks

image, code, variables, logdir = map(Path, sys.argv[1:])
logdir.mkdir(parents=True, exist_ok=True)
sockpath = logdir / "uefi-serial.sock"
sockpath.unlink(missing_ok=True)
nonce = "uefi" + secrets.token_hex(4)
checks = [
    (f"echo {nonce}-$(id -u)", nonce + "-0", None),
    (f"uname -a && echo {nonce}-u", nonce + "-u", r"(?im)^minix[ \t]+"),
    (f"pwd && echo {nonce}-p", nonce + "-p", r"(?m)^/[^ \t\r\n]*$"),
    (f"test -r /etc/passwd && echo {nonce}-r", nonce + "-r", None),
    # Exercise process creation, wait status and a real pipe through userland.
    (f'(exit 7) & p=$!; wait "$p"; test "$?" -eq 7 && echo {nonce}-w',
     nonce + "-w", None),
    (f'test "$(printf abc | tr a-z A-Z)" = ABC && echo {nonce}-i',
     nonce + "-i", None),
    # Use a unique directory on the snapshot-backed guest filesystem.
    # Require successful write, rename, read-back and cleanup.
    (f'd=/tmp/{nonce}; (umask 077; mkdir "$d" && cd "$d" && '
     f'printf %s {nonce} > a && mv a b && test "$(cat b)" = {nonce} && '
     f'rm b && cd / && rmdir "$d") && echo {nonce}-f',
     nonce + "-f", None),
    # Run the installed MINIX POSIX tests, not just shell builtins.
    # Each test works in an isolated directory; test63 needs an absolute
    # module path because common.start() changes the working directory.
    (f'd=/tmp/{nonce}-p1; (umask 077; mkdir "$d" && cd "$d" && '
     f'/usr/tests/minix-posix/test1 && cd / && rmdir "$d") && echo {nonce}-t1',
     nonce + "-t1", r"(?m)^Test +1 +ok[ \t]*$"),
    (f'd=/tmp/{nonce}-p2; (umask 077; mkdir "$d" && cd "$d" && '
     f'/usr/tests/minix-posix/test2 && cd / && rmdir "$d") && echo {nonce}-t2',
     nonce + "-t2", r"(?m)^Test +2 +ok[ \t]*$"),
    (f'd=/tmp/{nonce}-dl; (umask 077; mkdir "$d" && cd "$d" && '
     f'/usr/tests/minix-posix/test63 /usr/tests/minix-posix/mod && '
     f'cd / && rmdir "$d") && echo {nonce}-dl',
     nonce + "-dl", r"(?m)^Test +63 +ok[ \t]*$"),
]

# M05: test both database versions under an alternate root. The live
# /etc databases cannot supply the version for both fixtures.
for version in (0, 1):
    root = f"/tmp/{nonce}-pw{version}"
    marker = f"{nonce}-pw{version}"
    record = "m05:*:1234:1234::0:0:M05:/tmp:/bin/sh"
    updated = "m05:*:1235:1234::0:0:M05:/tmp:/bin/sh"
    checks.extend([
        (f'd={root}; (umask 077; mkdir "$d" && mkdir "$d/etc" && '
         f"printf '%s\\n' '{record}' > \"$d/etc/ptmp\" && "
         f'/usr/sbin/pwd_mkdb -V {version} -p -d "$d" "$d/etc/ptmp") && echo {marker}-create',
         marker + "-create", None),
        (f'd={root}; cp "$d/etc/master.passwd" "$d/etc/ptmp" && '
         f'/usr/sbin/pwd_mkdb -p -d "$d" "$d/etc/ptmp" && echo {marker}-rebuild',
         marker + "-rebuild", None),
        (f'd={root}; (umask 077; '
         f"printf '%s\\n' '{updated}' > \"$d/etc/ptmp\" && "
         f'/usr/sbin/pwd_mkdb -u m05 -V {version} -p -d "$d" "$d/etc/ptmp") '
         f'&& echo {marker}-update', marker + "-update", None),
        (f'd={root}; test -s "$d/etc/pwd.db" && test -s "$d/etc/spwd.db" && '
         f'grep "^m05:[*]:1235:1234:" "$d/etc/passwd" && '
         f'test ! -e "$d/etc/pwd.db.tmp" && test ! -e "$d/etc/spwd.db.tmp" && '
         f'rm -r "$d" && echo {marker}-verify', marker + "-verify", None),
    ])

# Rebuild the guest's real databases on its disposable QEMU snapshot.
# Preserve all account entries and check libc lookup after regeneration.
checks.append((
    f'(umask 077; p=/etc/{nonce}-ptmp; cp /etc/master.passwd "$p" && '
    f'/usr/sbin/pwd_mkdb -p "$p" && test "$(id -u root)" = 0) && echo {nonce}-pw-live',
    nonce + "-pw-live", None))

checks.extend(account_checks(nonce))

status = {"login": False, "reason": "UEFI boot not completed", "completed_checks": []}
with (logdir / "uefi-qemu.log").open("wb") as qlog, \
     (logdir / "uefi-serial.log").open("wb") as serial:
    proc = subprocess.Popen([
        "qemu-system-x86_64", "-machine", "pc,accel=tcg", "-cpu", "qemu64",
        "-m", "512", "-display", "none", "-nic", "none", "-no-reboot",
        "-drive", f"if=pflash,format=raw,readonly=on,file={code}",
        "-drive", f"if=pflash,format=raw,file={variables}",
        "-drive", f"file={image},format=raw,if=ide,snapshot=on",
        "-chardev", f"socket,id=console,path={sockpath},server=on,wait=on",
        "-serial", "chardev:console",
        "-d", "cpu_reset", "-D", str(logdir / "uefi-cpu-reset.log"),
    ], stdout=qlog, stderr=subprocess.STDOUT)
    try:
        until = time.monotonic() + 15
        while not sockpath.exists():
            if proc.poll() is not None or time.monotonic() > until:
                raise RuntimeError("QEMU serial socket not available")
            time.sleep(.1)
        with socket.socket(socket.AF_UNIX) as channel:
            channel.connect(str(sockpath))
            channel.settimeout(1)
            phase, index, seen = "boot", 0, ""
            interaction = None
            deadline = time.monotonic() + 300
            while time.monotonic() < deadline:
                if proc.poll() is not None:
                    raise RuntimeError(f"QEMU exited: {proc.returncode}")
                try:
                    data = channel.recv(8192)
                except socket.timeout:
                    continue
                if not data:
                    raise RuntimeError("QEMU serial closed")
                serial.write(data)
                serial.flush()
                seen += data.decode("ascii", "replace")
                clean = re.sub(r"\x1b\[[0-?]*[ -/]*[@-~]", "", seen).replace("\r", "")
                current = clean.rsplit("\n", 1)[-1].strip()
                if re.search(r"ERROR: ABORTING BOOT|MINIX startup failure:|VM: pagefault: SIGSEGV|kernel panic:|core system service died:", clean):
                    raise RuntimeError("MINIX guest startup failure")
                if phase == "boot" and re.fullmatch(r"(?:[\w.-]+ )?login:", current, re.I):
                    channel.sendall(b"root\r")
                    phase, seen = "auth", ""
                    deadline = time.monotonic() + 60
                elif phase == "auth" and re.fullmatch(r"(?:minix)?#", current):
                    interaction = AccountConversation(checks[index])
                    channel.sendall((checks[index][0] + "\r").encode())
                    phase, seen = "command", ""
                    deadline = time.monotonic() + 60
                elif phase == "command" and (reply := interaction.reply(clean, current)) is not None:
                    channel.sendall((reply + "\r").encode())
                    seen = ""
                    deadline = time.monotonic() + 60
                elif phase == "command" and re.fullmatch(r"(?:minix)?#", current):
                    command, marker, output = checks[index]
                    lines = clean.splitlines()
                    if marker in lines and (output is None or re.search(output, "\n".join(lines[:lines.index(marker)]))):
                        status["completed_checks"].append(command)
                        index += 1
                        if index == len(checks):
                            status.update(login=True, reason="OVMF native UEFI root login and all commands passed")
                            break
                        interaction = AccountConversation(checks[index])
                        channel.sendall((checks[index][0] + "\r").encode())
                        seen = ""
                        deadline = time.monotonic() + 60
                    else:
                        status["failed_check"] = command
                        raise RuntimeError(f"UEFI command returned without expected result: {command}")
            if not status["login"]:
                if phase == "command":
                    status["failed_check"] = checks[index][0]
                raise RuntimeError(f"Timeout in UEFI phase {phase}; checks passed {index}")
    except (OSError, RuntimeError) as error:
        status["reason"] = str(error)
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        sockpath.unlink(missing_ok=True)
(logdir / "uefi-boot-status.json").write_text(json.dumps(status, indent=2) + "\n")
print(json.dumps(status), flush=True)
if not status["login"]:
    for name in ("uefi-serial.log", "uefi-qemu.log", "uefi-cpu-reset.log"):
        print(f"--- {name} (tail) ---", flush=True)
        print((logdir / name).read_text(errors="replace")[-6000:], flush=True)
if "GITHUB_STEP_SUMMARY" in os.environ:
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        summary.write("\n### Native x64 UEFI HDD boot\n\n" + status["reason"] + "\n")
sys.exit(0 if status["login"] else 1)
