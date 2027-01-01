"""Bounded ordinary 2D VirtIO GPU scanout acceptance for a private guest."""
import re
from pathlib import Path
from qa_virtio_input import _qmp_fixture

RECEIPT = "two private VirtIO GPU pixel transfers, exact guest and scanout readback, clean restart"
COLORS = {1: b"\xff\x00\x00", 2: b"\x00\xff\x00"}
PIXELS = 1024
MAX_BYTES = 6 * 1024 * 1024 + 128


def guest_plan(nonce):
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("invalid GPU fixture nonce")
    dev = "/dev/" + nonce + "-gpu"
    tmp = "/tmp/" + nonce + "-gpu"
    checks, captures = [], {}

    def add(label, command):
        marker = nonce + "-gpu-" + label
        command += " && echo " + marker
        if len(command.encode("ascii")) > 240:
            raise ValueError("GPU fixture command exceeds serial canonical limit")
        checks.append((command, marker, None))
        return marker

    add("preflight", f"gdev={dev}; test -x /service/virtio_gpu && ! ( : < /dev/fb0 ) 2>/dev/null && test ! -e \"$gdev\" && test ! -L \"$gdev\"")
    add("node", 'mknod "$gdev" c 19 0 && chmod 600 "$gdev" && test -c "$gdev"')
    for attempt, color in COLORS.items():
        ref = f"{tmp}.{attempt}"
        bgrx = "".join("\\%03o" % value for value in color[::-1] + b"\x00")
        add(f"{attempt}-start", f"minix-service up /service/virtio_gpu -dev {dev}")
        add(f"{attempt}-reference", f"test ! -e {ref} && test ! -L {ref} && (umask 077; printf '{bgrx}' > {ref})")
        add(f"{attempt}-expand", f'p={ref}; test ! -e "$p.x" && test ! -L "$p.x" && (umask 077; for n in 1 2 3 4 5 6 7 8 9 10; do cat "$p" "$p" > "$p.x" && mv "$p.x" "$p" || exit 1; done) && test $(wc -c < "$p") -eq 4096')
        add(f"{attempt}-write", f"dd if={ref} of={dev} bs=4096 count=1")
        add(f"{attempt}-read", 'test ! -e "$p.r" && test ! -L "$p.r" && (umask 077; dd if="$gdev" of="$p.r" bs=4096 count=1) && test $(wc -c < "$p.r") -eq 4096')
        marker = add(f"{attempt}-compare", f"cmp {ref} {ref}.r")
        captures[marker] = attempt
        add(f"{attempt}-stop", f"minix-service down virtio_gpu && rm {ref} {ref}.r && test ! -e {ref} && test ! -e {ref}.r")
    add("cleanup", f"rm {dev} && test ! -e {dev}")
    return checks, captures


def verify_ppm(data, attempt):
    """QEMU emits P6, dimensions, maxval and packed RGB on aligned rows."""
    if attempt not in COLORS or len(data) > MAX_BYTES:
        raise ValueError("invalid GPU capture")
    match = re.match(rb"P6\n([1-9][0-9]{0,3}) ([1-9][0-9]{0,3})\n255\n", data)
    if not match:
        raise ValueError("unexpected QEMU PPM header")
    width, height = map(int, match.groups())
    total = width * height
    if width % 4 or width > 2048 or height > 2048 or not PIXELS < total <= 2 * 1024 * 1024:
        raise ValueError("unexpected GPU scanout geometry")
    pixels = data[match.end():]
    if len(pixels) != total * 3 or pixels[:PIXELS * 3] != COLORS[attempt] * PIXELS:
        raise ValueError("scanout pixels do not match guest pixels")
    if any(pixels[PIXELS * 3:]):
        raise ValueError("unexpected pixels beyond written framebuffer region")
    return [width, height]


def capture_scanout(qmp, logdir, attempt):
    if attempt not in COLORS:
        raise ValueError("unexpected GPU fixture attempt")
    path = Path(logdir).resolve() / f"virtio-gpu-{attempt}.ppm"
    if path.exists() or path.is_symlink():
        raise ValueError("GPU capture destination already exists")
    _qmp_fixture(qmp, "screendump", "fixture-gpu",
                 {"filename": str(path), "format": "ppm"}, 10)
    with path.open("rb") as source:
        return verify_ppm(source.read(MAX_BYTES + 1), attempt)


def qualification(status, serial, nonce):
    plan, _ = guest_plan(nonce)
    completed = status.get("completed_checks", [])
    if not all(completed.count(command) == 1 for command, _, _ in plan):
        raise ValueError("VirtIO GPU incomplete guest pixel checks")
    ready = re.findall(r"(?m)^virtio_gpu: scanout 0 ([1-9][0-9]*)x([1-9][0-9]*) BGRX ready\r?$", serial)
    if len(ready) != 2:
        raise ValueError("VirtIO GPU did not start its scanout twice")
    captures = status.get("virtio_gpu_captures", [])
    if ([v.get("attempt") for v in captures] != [1, 2] or
            [v.get("size") for v in captures] != [list(map(int, size)) for size in ready]):
        raise ValueError("VirtIO GPU missing actual scanout captures")
    return RECEIPT
