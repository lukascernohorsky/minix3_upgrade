"""M12c controlled AHCI refresh fixture (never a live system disk)."""
import hashlib
from pathlib import Path
import re
import tempfile

SECTOR = 512
DISK_BYTES = 16 * 1024 * 1024
DISK_SECTORS = DISK_BYTES // SECTOR


def validate_qemu_path(path):
    if any(char in str(path) for char in (",", "\r", "\n")):
        raise ValueError("invalid QEMU fixture path")


def validate_inputs(image, firmware, variables):
    """Only regular input files; QEMU may write the OVMF variables copy."""
    inputs = (Path(image), Path(firmware), Path(variables))
    for path in inputs:
        validate_qemu_path(path)
    if any(not p.is_file() or p.is_symlink() or not p.stat().st_size for p in inputs):
        raise ValueError("AHCI refresh requires regular, non-symlink input files")
    if any(a.samefile(b) for i, a in enumerate(inputs) for b in inputs[i + 1:]):
        raise ValueError("AHCI refresh inputs must be distinct files")


def tags(nonce):
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("invalid console nonce")
    return [nonce + "-m12c-" + name for name in ("anchor", "before", "after")]


def sector(tag):
    return tag.encode("ascii").ljust(SECTOR, b"\0")


def create_scratch(directory, nonce):
    """Exclusive private sparse file; caller owns and deletes the directory."""
    path = Path(directory) / "ahci-scratch.img"
    with path.open("xb") as disk:
        disk.write(sector(tags(nonce)[0]))
        disk.truncate(DISK_BYTES)
    return path


def verify_scratch(path, nonce):
    """Check all bytes, not just the areas written by the test."""
    expected = b"".join(sector(tag) for tag in tags(nonce)).ljust(DISK_BYTES, b"\0")
    actual = Path(path).read_bytes()
    if actual != expected:
        raise RuntimeError("AHCI scratch image differs from the expected three sectors")
    return hashlib.sha256(actual).hexdigest()


def guest_script(nonce):
    anchor, before, after = tags(nonce)
    # No setup, mount, partitioning or fsck is performed. Every dd process
    # terminates (closes its descriptor) before the controlled refresh.
    # The serial harness chunks a single-line script into canonical input;
    # literal newlines in those printf chunks would be interpreted by tty.
    return (
        'set -eu; export LC_ALL=C; umask 077; '
        f'd=/tmp/{nonce}-m12c; mkdir "$d"; '
        """trap 'rm -f "$d/anchor" "$d/before" "$d/after" "$d/text" "$d/read"; rmdir "$d"' EXIT; """
        'prove_ram_root() { test "$(sysenv bootramdisk)" = 1; '
        'test "$(sysenv ahci)" = yes; '
        """awk '$2 == "on" && $3 == "/" && $4 == "type" {root++; if ($1 == "bootramdisk" && $5 == "mfs") ok++} """
        """$1 ~ /^[/]dev[/]c[0-9]+d[0-9]+/ {busy=1} END {exit !(root == 1 && ok == 1 && !busy)}' /proc/mounts; """
        'test -b /dev/c0d0; '
        f'test "$(devsize /dev/c0d0)" = {DISK_SECTORS}; }}; '
        f'make_sector() {{ dd if=/dev/zero of="$d/$1" bs={SECTOR} count=1; '
        'printf %s "$2" > "$d/text"; '
        'dd if="$d/text" of="$d/$1" bs=1 conv=notrunc; }; '
        f'read_sector() {{ dd if=/dev/c0d0 of="$d/read" bs={SECTOR} skip="$1" count=1; '
        'cmp -s "$d/read" "$d/$2"; }; '
        f'make_sector anchor {anchor}; make_sector before {before}; make_sector after {after}; '
        'prove_ram_root; read_sector 0 anchor; '
        f'dd if="$d/before" of=/dev/c0d0 bs={SECTOR} seek=1 count=1 conv=notrunc; '
        'sync; read_sector 1 before; prove_ram_root; read_sector 0 anchor; '
        'minix-service refresh ahci_0; echo M12C_RS_REFRESH_COMPLETED; '
        'prove_ram_root; read_sector 0 anchor; read_sector 1 before; '
        f'dd if="$d/after" of=/dev/c0d0 bs={SECTOR} seek=2 count=1 conv=notrunc; '
        'sync; read_sector 2 after; read_sector 0 anchor; read_sector 1 before; '
        'echo M12C_AHCI_DATA_VERIFIED'
    )


def prepare_scratch(nonce):
    directory = tempfile.TemporaryDirectory(prefix="minix-m12c-")
    try:
        validate_qemu_path(directory.name)
        path = create_scratch(directory.name, nonce)
    except BaseException:
        directory.cleanup()
        raise
    return directory, path
