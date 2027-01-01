"""Bounded i386 VirtIO relative mouse and absolute tablet qualification in an isolated QEMU guest."""
import re
from qa_virtio_input import EVENT, _qmp_fixture

RECEIPT = "two private VirtIO mouse movement/button/wheel captures and clean restart"
VECTORS = {1: (7, -3), 2: (-5, 4)}
WHEEL_VALUES = {1: 1, 2: -1}
TABLET_RECEIPT = "two private VirtIO tablet absolute movement/button captures and clean restart"
TABLET_VECTORS = {1: (0, 32767), 2: (16384, 8192)}
# Independent expected MINIX absolute coordinates, from QEMU's 0..0x7fff
# axes and MINIX's documented 0..65535 projection.
TABLET_EXPECTED = {1: (0, 65535), 2: (32768, 16384)}


def _guest_plan(nonce, tablet):
    """Serial checks, fixed QMP pointer vector and exact record receipts."""
    profile = "tablet" if tablet else "mouse"
    tag = profile.upper()
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("invalid mouse fixture nonce")
    checks, inject, captures, nodes = [], {}, {}, {}

    def add(label, command):
        marker = nonce + "-v" + profile + "-" + label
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
        add(prefix + "start", f"minix-service up /service/virtio_input -label vio{profile} -args instance=0")
        marker = add(prefix + "node", f'for n in 1 2 3 4 5 6 7 8 9 10; do test -n "$(mnew)" && break; sleep 1; done; set -- $(mnew); test "$#" -eq 1 && mouse=$1 && echo "VIRTIO_{tag}=$mouse"')
        nodes[marker] = attempt
        marker = add(prefix + "ready", f'mcap=/tmp/{nonce}-{profile}-{attempt}; exec 3< "/dev/mouse$mouse"')
        inject[marker] = attempt
        record_count = 4 if tablet else 5
        marker = add(prefix + "capture", f'dd bs=20 count={record_count} <&3 > "$mcap" 2>/dev/null && test "$(wc -c < "$mcap")" -eq {20 * record_count} && echo VIRTIO_{tag}_BYTES && od -An -v -tx1 "$mcap"')
        captures[marker] = attempt
        add(prefix + "close", 'exec 3<&-; rm "$mcap"')
        add(prefix + "stop", f"minix-service down vio{profile}")
        add(prefix + "gone", 'for n in 1 2 3 4 5 6 7 8 9 10; do test "$(mscan)" = "$mbase" && break; sleep 1; done; test "$(mscan)" = "$mbase"')
    return checks, inject, captures, nodes


def guest_plan(nonce):
    return _guest_plan(nonce, False)


def tablet_plan(nonce):
    return _guest_plan(nonce, True)


def _read_node(lines, tablet):
    tag = "TABLET" if tablet else "MOUSE"
    found = [int(m.group(1)) for line in lines if (m := re.fullmatch(rf"VIRTIO_{tag}=([0-3])", line.strip()))]
    if len(found) != 1:
        raise RuntimeError("guest did not identify exactly one new mouse node")
    return found[0]


def read_node(lines):
    return _read_node(lines, False)


def tablet_node(lines):
    return _read_node(lines, True)


def _verify_events(lines, node, attempt, tablet):
    expected_vectors = TABLET_EXPECTED if tablet else VECTORS
    marker = "VIRTIO_TABLET_BYTES" if tablet else "VIRTIO_MOUSE_BYTES"
    if node not in range(4) or attempt not in expected_vectors:
        raise ValueError("invalid expected mouse event")
    if lines.count(marker) != 1:
        raise RuntimeError("missing/ambiguous mouse record block")
    parts = " ".join(lines[lines.index(marker) + 1:]).split()
    record_count = 4 if tablet else 5
    if len(parts) != record_count * EVENT.size or not all(re.fullmatch(r"[0-9a-fA-F]{2}", x) for x in parts):
        raise RuntimeError(f"expected exactly {record_count} complete pointer records")
    actual = list(EVENT.iter_unpack(bytes(int(x, 16) for x in parts)))
    x, y = expected_vectors[attempt]
    flags = 0 if tablet else 4
    # IDs are input server array indices, not device minors (FIRST_MOUSE_DEV=6).
    devid = node + 6
    expected = [(1, 0x30, x, flags, devid, 0, 0), (1, 0x31, y, flags, devid, 0, 0),
                (9, 1, 1, 0, devid, 0, 0), (9, 1, 0, 0, devid, 0, 0)]
    if not tablet:
        # MINIX maps REL_WHEEL to HID General Desktop Wheel (0x38).
        expected.append((1, 0x38, WHEEL_VALUES[attempt], 4, devid, 0, 0))
    if actual != expected:
        raise RuntimeError(f"unexpected private mouse events: {actual!r}")


def verify_events(lines, node, attempt):
    return _verify_events(lines, node, attempt, False)


def tablet_events(lines, node, attempt):
    return _verify_events(lines, node, attempt, True)


def qmp_mouse(path, attempt, timeout=5):
    """Send the selected fixed virtual movement, button and wheel vector."""
    if type(attempt) is not int or attempt not in VECTORS:
        raise ValueError("unexpected mouse fixture attempt")
    x, y = VECTORS[attempt]
    wheel = "wheel-up" if WHEEL_VALUES[attempt] > 0 else "wheel-down"
    events = [{"type": "rel", "data": {"axis": "x", "value": x}},
              {"type": "rel", "data": {"axis": "y", "value": y}},
              {"type": "btn", "data": {"button": "left", "down": True}},
              {"type": "btn", "data": {"button": "left", "down": False}},
              {"type": "btn", "data": {"button": wheel, "down": True}},
              {"type": "btn", "data": {"button": wheel, "down": False}}]
    _qmp_fixture(path, "input-send-event", "fixture-mouse", {"events": events}, timeout)

def qmp_tablet(path, attempt, timeout=5):
    """Send only the selected fixed virtual absolute movement/button vector."""
    if type(attempt) is not int or attempt not in TABLET_VECTORS:
        raise ValueError("unexpected tablet fixture attempt")
    x, y = TABLET_VECTORS[attempt]
    events = [{"type": "abs", "data": {"axis": "x", "value": x}},
              {"type": "abs", "data": {"axis": "y", "value": y}},
              {"type": "btn", "data": {"button": "left", "down": True}},
              {"type": "btn", "data": {"button": "left", "down": False}}]
    _qmp_fixture(path, "input-send-event", "fixture-tablet", {"events": events}, timeout)
