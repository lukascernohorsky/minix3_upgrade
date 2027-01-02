"""Private, read-only VirtIO 9P guest fixture (both PCI transports)."""
from pathlib import Path
import re
import stat

LINE = "minix-virtio-9p-ordinary-block-0123456789"
REPEATS = 300
BLOCKS = ((LINE + "\n") * REPEATS).encode("ascii")
RECEIPT = "two guest 9P mount/offset/EOF/nested/directory cycles, multi-block cmp, write/link denied"
SEEK_TAIL = "9p-tail"
SEEK = b"".join(f"{i:01024d}".encode("ascii") for i in range(8)) + SEEK_TAIL.encode("ascii")
DIR_COUNT = 128
DIR_NAME = "item-%03d-ordinary-directory-entry"
DIRS = {"left", "right", "many"}


def files(nonce):
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("invalid private 9P fixture nonce")
    expected = {"test-file": (nonce + "-p9\n").encode("ascii"), "blocks": BLOCKS,
                "seek": SEEK, "left/item": b"left-ordinary\n",
                "right/item": b"right-ordinary\n"}
    expected.update({("many/" + DIR_NAME % i): f"ordinary item {i}\n".encode("ascii")
                     for i in range(DIR_COUNT)})
    return expected


def create_export(root, nonce):
    root = Path(root)
    expected = files(nonce)
    root.mkdir(mode=0o700)
    for name in sorted(DIRS):
        (root / name).mkdir(mode=0o755)
    for name, value in expected.items():
        path = root / name
        with path.open("xb") as out:
            out.write(value)
        path.chmod(0o644)
    (root / "link").symlink_to("test-file")


def verify_export(root, nonce):
    root = Path(root)
    expected = files(nonce)
    if root.is_symlink() or not root.is_dir():
        raise ValueError("private 9P export must be a real directory")
    if {p.relative_to(root).as_posix() for p in root.rglob("*")} != set(expected) | DIRS | {"link"}:
        raise ValueError("private 9P export entries changed")
    for name in DIRS:
        if not stat.S_ISDIR((root / name).lstat().st_mode):
            raise ValueError("private 9P export directory changed")
    for name, value in expected.items():
        path = root / name
        if not stat.S_ISREG(path.lstat().st_mode) or path.stat().st_size != len(value):
            raise ValueError("private 9P export file type/size changed")
        if path.read_bytes() != value:
            raise ValueError("private 9P export bytes changed")
    link = root / "link"
    if not link.is_symlink() or link.readlink() != Path("test-file"):
        raise ValueError("private 9P export symlink changed")


def guest_plan(nonce):
    files(nonce)
    mount = f"/mnt/{nonce}-p9"
    reference = f"/tmp/{nonce}-p9-ref"
    checks = []

    def step(label, command):
        marker = nonce + "-p9-" + label
        checks.append((f"({command}) && echo {marker}", marker, None))

    step("prepare", f"mkdir {mount} && test ! -e {reference} && test ! -L {reference}")
    step("reference", f"umask 077; i=0; while [ \"$i\" -lt {REPEATS} ]; do "
         f"printf '%s\\n' {LINE} || exit 1; i=$((i+1)); done >{reference}")
    step("seek-reference", f'f={reference}.seek; test ! -e "$f" && test ! -L "$f" && '
         '(umask 077; i=3; while [ "$i" -lt 7 ]; do printf "%01024d" "$i" || exit 1; i=$((i+1)); done >"$f")')
    step("tail-reference", f'f={reference}.tail; test ! -e "$f" && test ! -L "$f" && '
         f"(umask 077; printf '%s' {SEEK_TAIL} >\"$f\")")
    step("dir-ref", f'f={reference}.dir; test ! -e "$f" && test ! -L "$f" && '
         f'(umask 077; i=0; while [ "$i" -lt {DIR_COUNT} ]; do printf "{DIR_NAME}\\n" "$i" || exit 1; i=$((i+1)); done >"$f")')
    for attempt in (1, 2):
        prefix = str(attempt) + "-"
        step(prefix + "mount", f"mount -r -t virtio_9p none {mount}")
        step(prefix + "metadata", f"test -f {mount}/test-file && test -f {mount}/blocks && "
             f"ls {mount} | grep '^test-file$'")
        step(prefix + "read", f'test "$(cat {mount}/test-file)" = {nonce}-p9')
        step(prefix + "blocks-size", f'c={reference}.copy; test ! -e "$c" && test ! -L "$c" && '
             f'umask 077 && cat {mount}/blocks >"$c" && test "$(wc -c <"$c")" -eq {len(BLOCKS)} && rm "$c"')
        step(prefix + "blocks", f"cmp {reference} {mount}/blocks")
        step(prefix + "nested-left", f'test -d {mount}/left && test "$(cat {mount}/left/item)" = left-ordinary')
        step(prefix + "nested-right", f'test -d {mount}/right && test "$(cat {mount}/right/item)" = right-ordinary')
        step(prefix + "seek-read", f'c={reference}.copy; test ! -e "$c" && test ! -L "$c" && (umask 077; dd if={mount}/seek bs=1024 skip=3 count=4 of="$c")')
        step(prefix + "seek-compare", f'c={reference}.copy; test $(wc -c <"$c") -eq 4096 && cmp {reference}.seek "$c" && rm "$c"')
        step(prefix + "tail-read", f'c={reference}.copy; test ! -e "$c" && test ! -L "$c" && (umask 077; dd if={mount}/seek bs=1024 skip=8 count=2 of="$c")')
        step(prefix + "tail-compare", f'c={reference}.copy; test $(wc -c <"$c") -eq {len(SEEK_TAIL)} && cmp {reference}.tail "$c" && rm "$c"')
        step(prefix + "many-list", f'c={reference}.copy; test ! -e "$c" && test ! -L "$c" && (umask 077; LC_ALL=C ls -1 {mount}/many >"$c")')
        step(prefix + "many-compare", f'c={reference}.copy; cmp {reference}.dir "$c" && rm "$c"')
        step(prefix + "deny-write", f"! (echo forbidden >{mount}/new-file)")
        step(prefix + "deny-link", f"! cat {mount}/link")
        step(prefix + "unchanged", f"test ! -e {mount}/new-file && cmp {reference} {mount}/blocks")
        step(prefix + "unmount", f"umount {mount}")
        step(prefix + "detached", f"test ! -e {mount}/test-file")
    step("cleanup", f"rm {reference} {reference}.seek {reference}.tail {reference}.dir && rmdir {mount}")
    if any(len(command.encode("ascii")) > 240 for command, _, _ in checks):
        raise ValueError("VirtIO 9P serial command too long")
    return checks


def qualification(status, serial, nonce):
    expected = [command for command, _, _ in guest_plan(nonce)]
    completed = status.get("completed_checks", [])
    if (status.get("login") is not True or any(completed.count(command) != 1 for command in expected) or
            [command for command in completed if command in expected] != expected):
        raise ValueError("missing completed VirtIO 9P guest checks")
    if serial.count("virtio_9p: read-only export minix-ro mounted") != 2:
        raise ValueError("both actual VirtIO 9P mount receipts not observed")
    return RECEIPT
