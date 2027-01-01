"""Bounded i386 VirtIO keyboard qualification in an isolated QEMU guest."""
import json
import re
import socket
import struct
import time

RECEIPT = "two private VirtIO keyboard press/release captures and clean restart"
EVENT = struct.Struct("<HHiHHII")
MAX_QMP_BYTES = 65536


def guest_plan(nonce):
    """Serial checks, QMP injection markers and exact event receipt markers."""
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("invalid keyboard fixture nonce")
    checks, inject, captures, nodes = [], {}, {}, {}

    def add(label, command):
        marker = nonce + "-vk-" + label
        command += " && echo " + marker
        if len(command.encode("ascii")) > 240:
            raise ValueError("keyboard fixture command exceeds serial canonical limit")
        checks.append((command, marker, None))
        return marker

    # Individual keyboard nodes are distinct from the multiplexer. Record
    # their availability before starting the only added input driver.
    add("scan", 'kscan() { for n in 0 1 2 3; do if ( : < /dev/kbd$n ) 2>/dev/null; then printf "%s " "$n"; fi; done; }; test -x /service/virtio_input')
    add("base", 'kbase=$(kscan) && sleep 1 && test "$(kscan)" = "$kbase"')
    add("new", 'knew() { for n in $(kscan); do case " $kbase " in *" $n "*) ;; *) printf "%s " "$n";; esac; done; }; test -z "$(knew)"')
    for attempt, key, hid in ((1, "a", 4), (2, "b", 5)):
        prefix = str(attempt) + "-"
        add(prefix + "start", "minix-service up /service/virtio_input -label viokbd -args instance=0")
        marker = add(prefix + "node", 'for n in 1 2 3 4 5 6 7 8 9 10; do test -n "$(knew)" && break; sleep 1; done; set -- $(knew); test "$#" -eq 1 && kbd=$1 && echo "VIRTIO_KBD=$kbd"')
        nodes[marker] = attempt
        marker = add(prefix + "ready", f'kcap=/tmp/{nonce}-kbd-{attempt}; exec 3< "/dev/kbd$kbd"')
        inject[marker] = key
        marker = add(prefix + "capture", 'dd bs=20 count=2 <&3 > "$kcap" 2>/dev/null && test "$(wc -c < "$kcap")" -eq 40 && echo VIRTIO_KBD_BYTES && od -An -v -tx1 "$kcap"')
        captures[marker] = (attempt, hid)
        add(prefix + "close", 'exec 3<&-; rm "$kcap"')
        add(prefix + "stop", "minix-service down viokbd")
        add(prefix + "gone", 'for n in 1 2 3 4 5 6 7 8 9 10; do test "$(kscan)" = "$kbase" && break; sleep 1; done; test "$(kscan)" = "$kbase"')
    return checks, inject, captures, nodes


def read_node(lines):
    found = [int(m.group(1)) for line in lines if (m := re.fullmatch(r"VIRTIO_KBD=([0-3])", line.strip()))]
    if len(found) != 1:
        raise RuntimeError("guest did not identify exactly one new keyboard node")
    return found[0]


def verify_events(lines, node, hid):
    if node not in range(4) or hid not in (4, 5):
        raise ValueError("invalid expected keyboard event")
    if lines.count("VIRTIO_KBD_BYTES") != 1:
        raise RuntimeError("missing/ambiguous keyboard record block")
    parts = " ".join(lines[lines.index("VIRTIO_KBD_BYTES") + 1:]).split()
    if len(parts) != 2 * EVENT.size or not all(re.fullmatch(r"[0-9a-fA-F]{2}", x) for x in parts):
        raise RuntimeError("expected exactly two complete keyboard records")
    actual = list(EVENT.iter_unpack(bytes(int(x, 16) for x in parts)))
    expected = [(7, hid, v, 0, node + 1, 0, 0) for v in (1, 0)]
    if actual != expected:
        raise RuntimeError(f"unexpected private keyboard events: {actual!r}")


def _qmp_fixture(path, name, request_id, arguments, timeout):
    """Bounded internal transport for the fixed, private guest fixtures."""
    deadline = time.monotonic() + timeout
    pending = b""
    received = 0

    def remaining():
        seconds = deadline - time.monotonic()
        if seconds <= 0:
            raise RuntimeError("keyboard QMP deadline exceeded")
        return seconds

    with socket.socket(socket.AF_UNIX) as monitor:
        monitor.settimeout(remaining())
        monitor.connect(str(path))

        def receive():
            nonlocal pending, received
            while b"\n" not in pending:
                monitor.settimeout(remaining())
                data = monitor.recv(min(4096, MAX_QMP_BYTES - received))
                if not data:
                    raise RuntimeError("keyboard QMP closed or receive limit reached")
                received += len(data)
                pending += data
            raw, pending = pending.split(b"\n", 1)
            try:
                result = json.loads(raw)
            except ValueError as exc:
                raise RuntimeError("invalid keyboard QMP response") from exc
            if not isinstance(result, dict):
                raise RuntimeError("invalid keyboard QMP message")
            return result

        def command(name, request_id, arguments=None):
            request = {"execute": name, "id": request_id}
            if arguments is not None:
                request["arguments"] = arguments
            monitor.settimeout(remaining())
            monitor.sendall((json.dumps(request) + "\n").encode())
            while True:
                result = receive()
                if "event" in result:
                    continue
                if result.get("id") != request_id or "error" in result or "return" not in result:
                    raise RuntimeError(f"keyboard QMP command failed: {result!r}")
                return

        if "QMP" not in receive():
            raise RuntimeError("missing keyboard QMP greeting")
        command("qmp_capabilities", "fixture-capabilities")
        command(name, request_id, arguments)


def qmp_key(path, key, timeout=5):
    """Send only the fixture's known key through its private QEMU socket."""
    if key not in ("a", "b"):
        raise ValueError("unexpected fixture key")
    _qmp_fixture(path, "send-key", "fixture-key", {"keys": [{"type": "qcode", "data": key}], "hold-time": 50}, timeout)
