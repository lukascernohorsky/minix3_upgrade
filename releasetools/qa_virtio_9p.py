"""Private, read-only VirtIO 9P guest fixture (both PCI transports)."""
from pathlib import Path
import re
import stat

LINE = "minix-virtio-9p-ordinary-block-0123456789"
REPEATS = 300
BLOCKS = ((LINE + "\n") * REPEATS).encode("ascii")
RECEIPT = "two guest mount/read/metadata/unmount cycles, multi-block cmp, write/link denied"


def files(nonce):
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("invalid private 9P fixture nonce")
    return {"test-file": (nonce + "-p9\n").encode("ascii"), "blocks": BLOCKS}


def create_export(root, nonce):
    root = Path(root)
    expected = files(nonce)
    root.mkdir(mode=0o700)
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
    if {p.name for p in root.iterdir()} != set(expected) | {"link"}:
        raise ValueError("private 9P export entries changed")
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
    for attempt in (1, 2):
        prefix = str(attempt) + "-"
        step(prefix + "mount", f"mount -r -t virtio_9p none {mount}")
        step(prefix + "metadata", f"test -f {mount}/test-file && test -f {mount}/blocks && "
             f"ls {mount} | grep '^test-file$'")
        step(prefix + "read", f'test "$(cat {mount}/test-file)" = {nonce}-p9')
        step(prefix + "blocks-size", f'c={reference}.copy; test ! -e "$c" && test ! -L "$c" && '
             f'umask 077 && cat {mount}/blocks >"$c" && test "$(wc -c <"$c")" -eq {len(BLOCKS)} && rm "$c"')
        step(prefix + "blocks", f"cmp {reference} {mount}/blocks")
        step(prefix + "deny-write", f"! (echo forbidden >{mount}/new-file)")
        step(prefix + "deny-link", f"! cat {mount}/link")
        step(prefix + "unchanged", f"test ! -e {mount}/new-file && cmp {reference} {mount}/blocks")
        step(prefix + "unmount", f"umount {mount}")
        step(prefix + "detached", f"test ! -e {mount}/test-file")
    step("cleanup", f"rm {reference} && rmdir {mount}")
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
