"""Require a real guest shutdown event, not an ordinary QEMU process exit."""
import json
import select
import socket
import time


def verify_poweroff(path, channel, timeout=90, *, serial=None):
    end = time.monotonic() + timeout
    with socket.socket(socket.AF_UNIX) as monitor:
        monitor.settimeout(timeout)
        monitor.connect(str(path))
        with monitor.makefile("rwb", buffering=0) as stream:
            def receive():
                remaining = end - time.monotonic()
                if remaining <= 0:
                    raise RuntimeError("ACPI poweroff timed out")
                monitor.settimeout(remaining)
                line = stream.readline()
                if not line:
                    raise RuntimeError("QMP closed before guest poweroff")
                return json.loads(line)

            if "QMP" not in receive():
                raise RuntimeError("missing QMP greeting")
            stream.write(b'{"execute":"qmp_capabilities"}\n')
            while True:
                result = receive()
                if "error" in result:
                    raise RuntimeError(f"QMP capability negotiation failed: {result}")
                if "return" in result:
                    break
            # Exercise RB_POWERDOWN directly on the disposable guest. Keep
            # draining the console while waiting for the independent QMP event.
            channel.sendall(b"/sbin/halt -p\r")
            readers = [monitor]
            if serial is not None:
                readers.append(channel)
            while True:
                remaining = end - time.monotonic()
                if remaining <= 0:
                    raise RuntimeError("ACPI poweroff timed out")
                ready, _, _ = select.select(readers, [], [], remaining)
                if not ready:
                    raise RuntimeError("ACPI poweroff timed out")
                if channel in ready:
                    data = channel.recv(8192)
                    if data:
                        serial.write(data)
                        serial.flush()
                    else:
                        readers.remove(channel)
                if monitor not in ready:
                    continue
                event = receive()
                if event.get("event") == "SHUTDOWN":
                    if event.get("data", {}).get("reason") != "guest-shutdown":
                        raise RuntimeError(f"unexpected shutdown reason: {event}")
                    return
                if event.get("event") == "RESET":
                    raise RuntimeError("guest reset instead of powering off")
