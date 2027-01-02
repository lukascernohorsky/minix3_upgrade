"""Bounded ordinary 2D VirtIO GPU scanout acceptance for a private guest."""
import re
from pathlib import Path
from qa_virtio_input import _qmp_fixture

RECEIPT = "two private VirtIO GPU cross-row pixel transfers and offset overwrites, exact guest and scanout readback, clean restart"
COLORS = {1: (b"\xff\x00\x00", b"\x00\x00\xff"),
          2: (b"\x00\xff\x00", b"\xff\xff\x00")}
# 2048 pixels exceed a complete scanline at both supported resolutions.
PIXELS = 2048
PROFILES = {"1024x768": (1024, 768), "1920x1080": (1920, 1080)}
HEADER_LIMIT = 128


def geometry(profile):
    if profile not in PROFILES:
        raise ValueError("unsupported GPU fixture resolution")
    return PROFILES[profile]


def capture_limit(profile):
    width, height = geometry(profile)
    return width * height * 3 + HEADER_LIMIT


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
    for attempt, colors in COLORS.items():
        ref = f"{tmp}.{attempt}"
        bgrx = "".join("\\%03o" % value for color in colors for value in color[::-1] + b"\x00")
        add(f"{attempt}-start", f"minix-service up /service/virtio_gpu -dev {dev}")
        add(f"{attempt}-reference", f"test ! -e {ref} && test ! -L {ref} && (umask 077; printf '{bgrx}' > {ref})")
        add(f"{attempt}-expand", f'p={ref}; test ! -e "$p.x" && test ! -L "$p.x" && (umask 077; for n in 1 2 3 4 5 6 7 8 9 10; do cat "$p" "$p" > "$p.x" && mv "$p.x" "$p" || exit 1; done) && test $(wc -c < "$p") -eq 8192')
        add(f"{attempt}-write", f"dd if={ref} of={dev} bs=4096 count=2")
        add(f"{attempt}-read", 'test ! -e "$p.r" && test ! -L "$p.r" && (umask 077; dd if="$gdev" of="$p.r" bs=4096 count=2) && test $(wc -c < "$p.r") -eq 8192')
        add(f"{attempt}-compare", f"cmp {ref} {ref}.r")
        # Replace the second 4096-byte block with the opposite pixel phase,
        # leaving the first block untouched. Verify the whole frame region.
        add(f"{attempt}-phase", 'test ! -e "$p.o" && test ! -L "$p.o" && (umask 077; dd if="$p" of="$p.o" bs=4 skip=1 count=1024) && test $(wc -c < "$p.o") -eq 4096')
        add(f"{attempt}-overwrite", 'dd if="$p.o" of="$gdev" bs=4096 seek=1 count=1 conv=notrunc && dd if="$p.o" of="$p" bs=4096 seek=1 count=1 conv=notrunc')
        add(f"{attempt}-reread", 'dd if="$gdev" of="$p.r" bs=4096 count=2 && test $(wc -c < "$p.r") -eq 8192')
        marker = add(f"{attempt}-recompare", 'cmp "$p" "$p.r"')
        captures[marker] = attempt
        add(f"{attempt}-stop", f'minix-service down virtio_gpu && rm "$p" "$p.r" "$p.o" && test ! -e "$p" && test ! -e "$p.r" && test ! -e "$p.o"')
    add("cleanup", f"rm {dev} && test ! -e {dev}")
    return checks, captures


def verify_ppm(data, attempt, profile="1024x768"):
    """QEMU emits P6, dimensions, maxval and packed RGB on aligned rows."""
    if attempt not in COLORS or len(data) > capture_limit(profile):
        raise ValueError("invalid GPU capture")
    match = re.match(rb"P6\n([1-9][0-9]{0,3}) ([1-9][0-9]{0,3})\n255\n", data)
    if not match:
        raise ValueError("unexpected QEMU PPM header")
    width, height = map(int, match.groups())
    total = width * height
    if ((width, height) != geometry(profile) or width % 4 or
            width > 2048 or height > 2048 or not PIXELS < total <= 2 * 1024 * 1024):
        raise ValueError("unexpected GPU scanout geometry")
    pixels = data[match.end():]
    first, second = COLORS[attempt]
    expected = (first + second) * (PIXELS // 4) + (second + first) * (PIXELS // 4)
    if len(pixels) != total * 3 or pixels[:PIXELS * 3] != expected:
        raise ValueError("scanout pixels do not match guest pixels")
    if any(pixels[PIXELS * 3:]):
        raise ValueError("unexpected pixels beyond written framebuffer region")
    return [width, height]


def capture_scanout(qmp, logdir, attempt, profile="1024x768"):
    if attempt not in COLORS:
        raise ValueError("unexpected GPU fixture attempt")
    limit = capture_limit(profile)
    path = Path(logdir).resolve() / f"virtio-gpu-{attempt}.ppm"
    if path.exists() or path.is_symlink():
        raise ValueError("GPU capture destination already exists")
    _qmp_fixture(qmp, "screendump", "fixture-gpu",
                 {"filename": str(path), "format": "ppm"}, 10)
    with path.open("rb") as source:
        return verify_ppm(source.read(limit + 1), attempt, profile)


def qualification(status, serial, nonce, profile="1024x768"):
    expected = list(geometry(profile))
    plan, _ = guest_plan(nonce)
    completed = status.get("completed_checks", [])
    commands = [command for command, _, _ in plan]
    if [command for command in completed if command in commands] != commands:
        raise ValueError("VirtIO GPU incomplete guest pixel checks")
    ready = re.findall(r"(?m)^virtio_gpu: scanout 0 ([1-9][0-9]*)x([1-9][0-9]*) BGRX ready\r?$", serial)
    if [list(map(int, size)) for size in ready] != [expected, expected]:
        raise ValueError("VirtIO GPU did not start its scanout twice")
    captures = status.get("virtio_gpu_captures", [])
    if ([v.get("attempt") for v in captures] != [1, 2] or
            [v.get("size") for v in captures] != [expected, expected]):
        raise ValueError("VirtIO GPU missing actual scanout captures")
    return RECEIPT
