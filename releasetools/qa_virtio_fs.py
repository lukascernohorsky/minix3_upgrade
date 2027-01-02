"""Private, read-only VirtIO-FS guest fixture and serial qualification."""
from pathlib import Path
import re
import stat

RECEIPT = "two private VirtIO-FS read-only mount/offset/EOF/directory/independent-open/unmount cycles"
LINE = "minix-virtio-fs-ordinary-block-0123456789"
REPEATS = 300
FILES = {"test-file": b"minix-virtio-fs-readonly\n",
         "blocks": ((LINE + "\n") * REPEATS).encode("ascii"),
         "nested/item": b"nested-ordinary\n",
         "nested/left/item": b"left-ordinary\n",
         "nested/right/item": b"right-ordinary\n",
         "cursor": b"alpha\nbeta\ngamma\n",
         "empty": b""}
SEEK_TAIL = "seek-tail"
FILES["seek"] = b"".join(f"{i:01024d}".encode("ascii") for i in range(8)) + SEEK_TAIL.encode("ascii")
DIR_COUNT = 128
DIR_NAME = "item-%03d-ordinary-directory-entry"
FILES.update({("many/" + DIR_NAME % i): f"ordinary item {i}\n".encode("ascii")
              for i in range(DIR_COUNT)})
DIRS = {"nested", "nested/left", "nested/right", "many"}


def create_export(root):
    root = Path(root)
    root.mkdir(mode=0o700)
    for name in sorted(DIRS):
        (root / name).mkdir(mode=0o755)
    for name, value in FILES.items():
        path = root / name
        with path.open("xb") as file:
            file.write(value)
        path.chmod(0o644)


def verify_export(root):
    root = Path(root)
    if root.is_symlink() or not root.is_dir():
        raise ValueError("private export must be a real directory")
    found = set()
    for path in root.rglob("*"):
        name = path.relative_to(root).as_posix()
        mode = path.lstat().st_mode
        found.add(name)
        if name in DIRS:
            if not stat.S_ISDIR(mode):
                raise ValueError("fixture directory changed")
        elif name not in FILES or not stat.S_ISREG(mode) or path.read_bytes() != FILES[name]:
            raise ValueError("fixture file changed or unexpected entry")
    if found != set(FILES) | DIRS:
        raise ValueError("fixture entries missing")
    return True


def qemu_options(path):
    path = Path(path)
    if (not path.is_absolute() or path.is_symlink() or
            not stat.S_ISSOCK(path.lstat().st_mode) or
            not re.fullmatch(r"/[A-Za-z0-9_./-]+", str(path)) or
            len(str(path).encode()) >= 104):
        raise ValueError("VirtIO-FS requires a private absolute Unix socket")
    return ["-object", "memory-backend-memfd,id=minixfsmem,share=on,size=512M",
            "-numa", "node,memdev=minixfsmem",
            "-chardev", f"socket,id=minixfs,path={path}",
            "-device", "vhost-user-fs-pci,chardev=minixfs,tag=minix-ro,num-request-queues=1"]


def guest_plan(nonce):
    if not re.fullmatch(r"[a-z0-9]{1,24}", nonce):
        raise ValueError("invalid serial nonce")
    mount = f"/mnt/{nonce}-fs"
    reference = f"/tmp/{nonce}-fs-ref"
    checks = []

    def step(label, command):
        marker = nonce + "-fs-" + label
        checks.append((f"({command}) && echo {marker}", marker, None))

    step("prepare", f"mkdir {mount} && test ! -e {reference} && test ! -e {reference}.copy")
    step("reference", f"i=0; while [ \"$i\" -lt {REPEATS} ]; do "
         f"printf '%s\\n' {LINE} || exit 1; i=$((i+1)); done >{reference}")
    step("seek-reference", f'f={reference}.seek; test ! -e "$f" && test ! -L "$f" && '
         '(umask 077; i=3; while [ "$i" -lt 7 ]; do printf "%01024d" "$i" || exit 1; i=$((i+1)); done >"$f")')
    step("tail-reference", f'f={reference}.tail; test ! -e "$f" && test ! -L "$f" && '
         f"(umask 077; printf '%s' {SEEK_TAIL} >\"$f\")")
    step("dir-ref", f'f={reference}.dir; test ! -e "$f" && test ! -L "$f" && '
         f'(umask 077; i=0; while [ "$i" -lt {DIR_COUNT} ]; do printf "{DIR_NAME}\\n" "$i" || exit 1; i=$((i+1)); done >"$f")')
    for attempt in (1, 2):
        prefix = str(attempt) + "-"
        step(prefix + "mount", f"mount -r -t virtio_fs none {mount}")
        step(prefix + "metadata", f"test -f {mount}/test-file && test -d {mount}/nested && "
             f"ls {mount} | grep '^blocks$'")
        step(prefix + "read", f'test "$(cat {mount}/test-file)" = minix-virtio-fs-readonly && '
             f'test "$(cat {mount}/nested/item)" = nested-ordinary')
        step(prefix + "nested-distinct", f'cd {mount} && test "$(cat nested/left/item)" = left-ordinary && '
             f'test "$(cat nested/right/item)" = right-ordinary')
        step(prefix + "independent-open", f'cd {mount} && exec 3<cursor 4<cursor && '
             'read a <&3 && read b <&4 && read c <&3 && read d <&4 && test "$a/$b/$c/$d" = alpha/alpha/beta/beta')
        step(prefix + "reopen", f'cd {mount} && exec 3<cursor && read a <&3 && '
             'read b <&3 && read c <&3 && test "$a/$b/$c" = alpha/beta/gamma')
        step(prefix + "empty-read", f'cd {mount} && test -f empty && test ! -s empty && '
             'test "$(wc -c <empty)" -eq 0')
        step(prefix + "blocks-meta", f"test -f {mount}/blocks && test -s {mount}/blocks")
        step(prefix + "blocks-size", f'c={reference}.copy; cat {mount}/blocks >"$c" && '
             f'test "$(wc -c <"$c")" -eq {len(FILES["blocks"])} && rm "$c"')
        step(prefix + "blocks", f"cmp {reference} {mount}/blocks")
        step(prefix + "seek-read", f'c={reference}.copy; test ! -e "$c" && test ! -L "$c" && dd if={mount}/seek bs=1024 skip=3 count=4 of="$c"')
        step(prefix + "seek-compare", f'c={reference}.copy; test $(wc -c <"$c") -eq 4096 && cmp {reference}.seek "$c" && rm "$c"')
        step(prefix + "tail-read", f'c={reference}.copy; test ! -e "$c" && test ! -L "$c" && dd if={mount}/seek bs=1024 skip=8 count=2 of="$c"')
        step(prefix + "tail-compare", f'c={reference}.copy; test $(wc -c <"$c") -eq {len(SEEK_TAIL)} && cmp {reference}.tail "$c" && rm "$c"')
        step(prefix + "many-list", f'c={reference}.copy; test ! -e "$c" && test ! -L "$c" && LC_ALL=C ls -1 {mount}/many >"$c"')
        step(prefix + "many-compare", f'c={reference}.copy; cmp {reference}.dir "$c" && rm "$c"')
        step(prefix + "deny-write", f"! (printf forbidden >{mount}/new-file)")
        step(prefix + "deny-mkdir", f"! mkdir {mount}/new-dir")
        step(prefix + "unchanged", f"test ! -e {mount}/new-file && test ! -e {mount}/new-dir && "
             f"cmp {reference} {mount}/blocks")
        step(prefix + "unmount", f"umount {mount}")
        step(prefix + "detached", f"test ! -e {mount}/test-file")
    step("cleanup", f"rm {reference} {reference}.seek {reference}.tail {reference}.dir && rmdir {mount}")
    if any(len(command.encode("ascii")) > 240 for command, _, _ in checks):
        raise ValueError("VirtIO-FS serial command too long")
    return checks


def qualification(status, serial, nonce):
    # A successful shell sequence and two actual driver mount receipts are
    # both required. Neither a model nor a successful boot proves the FS.
    expected = [command for command, _, _ in guest_plan(nonce)]
    completed = status.get("completed_checks", [])
    if (status.get("login") is not True or completed[-len(expected):] != expected or
            any(completed.count(command) != 1 for command in expected)):
        raise ValueError("missing completed VirtIO-FS guest checks")
    marker = "virtio_fs: read-only export minix-ro mounted"
    if serial.count(marker) != 2:
        raise ValueError("both actual VirtIO-FS mount receipts not observed")
    negotiated = re.findall(r"virtio_fs: negotiated FUSE 7\.(2[3-9]|3[01]) \(no optional flags\)", serial)
    if len(negotiated) != 2:
        raise ValueError("both actual FUSE negotiation receipts not observed")
    return RECEIPT


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("create", "verify"))
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    if args.action == "create":
        create_export(args.directory)
    else:
        verify_export(args.directory)
        print("VIRTIO_FS_PRIVATE_EXPORT_UNCHANGED")
