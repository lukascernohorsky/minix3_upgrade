"""Bounded i386 VirtIO relative mouse qualification in an isolated QEMU guest."""
import re
from qa_virtio_input import EVENT, _qmp_fixture

RECEIPT = "two private VirtIO mouse movement/button captures and clean restart"
VECTORS = {1: (7, -3), 2: (-5, 4)}


def guest_plan(nonce):
    """Serial checks, fixed QMP pointer vector and exact record receipts."""
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("invalid mouse fixture nonce")
    checks, inject, captures, nodes = [], {}, {}, {}

    def add(label, command):
        marker = nonce + "-vmouse-" + label
        command += " && echo " + marker
        if len(command.encode("ascii")) > 240:
            raise ValueError("mouse fixture command exceeds serial canonical limit")
        checks.append((command, marker, None))
        return marker

    add("scan", 'mscan() { for n in 0 1 2 3; do if ( : < /dev/mouse$n ) 2>/dev/null; then printf "%s " "$n"; fi; done; }; test -x /service/virtio_input')
    add("base", 'mbase=$(mscan) && sleep 1 && test "$(mscan)" = "$mbase"')
    add("new", 'mnew() { for n in $(mscan); do case " $mbase " in *" $n "*) ;; *) printf "%s " "$n";; esac; done; }; test -z "$(mnew)"')
    for attempt in (1, 2):
        prefix = str(attempt) + "-"
        add(prefix + "start", "minix-service up /service/virtio_input -label viomouse -args instance=0")
        marker = add(prefix + "node", 'for n in 1 2 3 4 5 6 7 8 9 10; do test -n "$(mnew)" && break; sleep 1; done; set -- $(mnew); test "$#" -eq 1 && mouse=$1 && echo "VIRTIO_MOUSE=$mouse"')
        nodes[marker] = attempt
        marker = add(prefix + "ready", f'mcap=/tmp/{nonce}-mouse-{attempt}; exec 3< "/dev/mouse$mouse"')
        inject[marker] = attempt
        marker = add(prefix + "capture", 'dd bs=20 count=4 <&3 > "$mcap" 2>/dev/null && test "$(wc -c < "$mcap")" -eq 80 && echo VIRTIO_MOUSE_BYTES && od -An -v -tx1 "$mcap"')
        captures[marker] = attempt
        add(prefix + "close", 'exec 3<&-; rm "$mcap"')
        add(prefix + "stop", "minix-service down viomouse")
        add(prefix + "gone", 'for n in 1 2 3 4 5 6 7 8 9 10; do test "$(mscan)" = "$mbase" && break; sleep 1; done; test "$(mscan)" = "$mbase"')
    return checks, inject, captures, nodes


def read_node(lines):
    found = [int(m.group(1)) for line in lines if (m := re.fullmatch(r"VIRTIO_MOUSE=([0-3])", line.strip()))]
    if len(found) != 1:
        raise RuntimeError("guest did not identify exactly one new mouse node")
    return found[0]


def verify_events(lines, node, attempt):
    if node not in range(4) or attempt not in VECTORS:
        raise ValueError("invalid expected mouse event")
    if lines.count("VIRTIO_MOUSE_BYTES") != 1:
        raise RuntimeError("missing/ambiguous mouse record block")
    parts = " ".join(lines[lines.index("VIRTIO_MOUSE_BYTES") + 1:]).split()
    if len(parts) != 4 * EVENT.size or not all(re.fullmatch(r"[0-9a-fA-F]{2}", x) for x in parts):
        raise RuntimeError("expected exactly four complete mouse records")
    actual = list(EVENT.iter_unpack(bytes(int(x, 16) for x in parts)))
    x, y = VECTORS[attempt]
    # IDs are input server array indices, not device minors (FIRST_MOUSE_DEV=6).
    devid = node + 6
    expected = [(1, 0x30, x, 4, devid, 0, 0), (1, 0x31, y, 4, devid, 0, 0),
                (9, 1, 1, 0, devid, 0, 0), (9, 1, 0, 0, devid, 0, 0)]
    if actual != expected:
        raise RuntimeError(f"unexpected private mouse events: {actual!r}")


def qmp_mouse(path, attempt, timeout=5):
    """Send only the selected fixed virtual relative movement/button vector."""
    if type(attempt) is not int or attempt not in VECTORS:
        raise ValueError("unexpected mouse fixture attempt")
    x, y = VECTORS[attempt]
    events = [{"type": "rel", "data": {"axis": "x", "value": x}},
              {"type": "rel", "data": {"axis": "y", "value": y}},
              {"type": "btn", "data": {"button": "left", "down": True}},
              {"type": "btn", "data": {"button": "left", "down": False}}]
    _qmp_fixture(path, "input-send-event", "fixture-mouse", {"events": events}, timeout)
