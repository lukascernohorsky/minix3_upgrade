"""Exercise the CPL3 monitor over QEMU's private COM1 socket."""
import re
import secrets
import socket
import sys
import time
from pathlib import Path

case = Path(sys.argv[1])
deadline = time.monotonic() + 55
prompt = b"amd64> "
with socket.socket(socket.AF_UNIX) as tty, (case / "serial.log").open("wb") as log:
    while True:
        try:
            tty.connect(str(case / "console"))
            break
        except (FileNotFoundError, ConnectionRefusedError):
            if time.monotonic() >= deadline:
                raise
            time.sleep(.05)

    def until(token):
        response = bytearray()
        while not response.endswith(token):
            tty.settimeout(max(.01, deadline - time.monotonic()))
            block = tty.recv(4096)
            if not block or time.monotonic() >= deadline or len(response) > 65536:
                raise RuntimeError(f"serial failure waiting for {token!r}")
            log.write(block)
            log.flush()
            response.extend(block)
            if b"CPU EXCEPTION" in response or b"INVALID STATE" in response:
                raise RuntimeError("guest fault")
        return bytes(response).replace(b"\r", b"")

    def command(line, expected):
        tty.sendall(line + b"\r")
        value = until(prompt)
        if value != line + b"\n" + expected + b"\n" + prompt:
            raise RuntimeError(repr(value))

    def ticks():
        tty.sendall(b"ticks\r")
        match = re.fullmatch(rb"ticks\n([0-9]+) ticks\namd64> ", until(prompt))
        if not match:
            raise RuntimeError("bad clock response")
        return int(match[1])

    until(prompt)
    command(b"help", b"help echo ps ticks halt")
    command(b"ps", b"2 monitor runnable\n1 console receiving")
    start = ticks()
    nonce = secrets.token_hex(8).encode()
    command(b"echo " + nonce, nonce)
    command(b"invalid", b"unknown command")
    time.sleep(.10)
    if ticks() <= start:
        raise RuntimeError("IRQ0 stopped while the console was waiting")
    tty.sendall(b"halt\r")
    until(b"AMD64 CORE: HALTED\r\n")
    print("PASS: live process state, fresh echo, error handling, advancing ticks and halt")
