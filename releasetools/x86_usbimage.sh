#!/usr/bin/env bash
# Native Legacy BIOS installer. BIOS reads the entire memory service from
# USB; the installer runs from RAM without a native USB storage driver.
set -eo pipefail

: "${ARCH:=i386}"
: "${OBJ:=../obj.${ARCH}}"
: "${TOOLCHAIN_TRIPLET:=i586-elf32-minix-}"
: "${BUILDSH:=build.sh}"
: "${SETS:=minix-base}"
: "${IMG:=minix_x86_usb_bios.img}"

[[ "$ARCH" == i386 && -f "$BUILDSH" ]] || {
    echo "Run the i386 BIOS USB builder from the source root" >&2
    exit 2
}
# This is an image builder, never a writer for an existing disk or file.
[[ ! -e "$IMG" && ! -L "$IMG" ]] || {
    echo "Refusing to overwrite existing output: $IMG" >&2
    exit 2
}
IMG=$(realpath -m "$IMG")
parent=$(dirname "$IMG")
[[ -d "$parent" && "$parent" != *[[:space:]]* ]] || exit 2
stage=$(mktemp -d "$parent/.minix-bios-usb.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
WORK_DIR="$stage/work"
BUNDLE_SETS=1
BOOTXX_SECS=32
. releasetools/image.defaults
. releasetools/image.functions

build_workdir "$SETS"
workdir_add_ramdisk_files
cp releasetools/release/cd/etc/issue "$ROOT_DIR/etc/issue"
add_file_spec etc/issue extra.cdfiles
bundle_packages "$BUNDLE_PACKAGES"
create_input_spec
create_protos ""

# Select exactly the native MINIX boot module sequence. Never copy a
# wildcard that accidentally includes stale or architecture-specific files.
modules=(mod01_ds mod02_rs mod03_pm mod04_sched mod05_vfs mod06_memory
         mod07_tty mod08_mib mod09_vm mod10_pfs mod11_mfs mod12_init)
for item in kernel "${modules[@]}"; do
    test -s "$MODDIR/$item"
    cp -L "$MODDIR/$item" "$WORK_DIR/$item"
done

# As with UEFI, leave space for installer logs and transient files even
# though this BIOS-only medium has no ESP. A bounded image fits the intended
# 2 GiB test profile; QEMU and physical qualification are still required.
if [[ -n ${RAMDISK_SIZE:-} ]]; then
    [[ "$RAMDISK_SIZE" =~ ^[1-9][0-9]{0,8}$ ]] &&
        (( RAMDISK_SIZE % 4096 == 0 && RAMDISK_SIZE <= 896*1024*1024 )) || exit 2
    create_ramdisk_image "$RAMDISK_SIZE"
else
    create_ramdisk_image "" $((96 * 1024 * 1024))
fi
test -s "$WORK_DIR/mod06_memory"
test "$(wc -c < "$WORK_DIR/mod06_memory")" -le $((896 * 1024 * 1024))

# Stage only loader files on the outer MFS. Do not copy the unpacked
# distribution here: it is already inside the memory module.
ROOT_DIR="$stage/boot"
mkdir "$ROOT_DIR"
printf '. type=dir uid=0 gid=0 mode=0755\n' > "$WORK_DIR/extra.boot"
for item in kernel "${modules[@]}"; do
    mv "$WORK_DIR/$item" "$ROOT_DIR/$item"
    add_file_spec "$item" extra.boot
done
cat > "$ROOT_DIR/boot.cfg" <<'BOOTCFG'
banner=MINIX 3 Legacy BIOS USB installer
menu=Install MINIX 3 (IDE compatible SATA):multiboot /kernel bootramdisk=1
menu=Install MINIX 3 (AHCI SATA):multiboot /kernel bootramdisk=1 ahci=yes
menu=Edit menu option:edit
menu=Drop to boot prompt:prompt
clear=1
timeout=5
default=1
BOOTCFG
for module in "${modules[@]}"; do
    printf 'load=/%s\n' "$module" >> "$ROOT_DIR/boot.cfg"
done
cp "$DESTDIR/usr/mdec/boot_monitor" "$ROOT_DIR/boot_monitor"
add_file_spec boot.cfg extra.boot
add_file_spec boot_monitor extra.boot
"$CROSS_TOOLS/nbtoproto" -b "$ROOT_DIR" -o "$WORK_DIR/proto.boot" < "$WORK_DIR/extra.boot"

raw="$stage/usb.img"
bytes=$("$CROSS_TOOLS/nbmkfs.mfs" -d -I "$((BOOTXX_SECS * 512))" "$raw" "$WORK_DIR/proto.boot")
[[ "$bytes" =~ ^[1-9][0-9]{0,9}$ ]] && (( bytes % 512 == 0 )) || exit 1
sectors=$((bytes / 512))
"$CROSS_TOOLS/nbpartition" -m "$raw" "$BOOTXX_SECS" "81:${sectors}*"
"$CROSS_TOOLS/nbinstallboot" -f -m i386 "$raw" "$DESTDIR/usr/mdec/bootxx_minixfs3"
# Validate the actual raw MBR, including the active partition, rather than
# merely trusting a zero exit status from the tools.
python3 - "$raw" "$BOOTXX_SECS" "$sectors" <<'PYIMG'
from pathlib import Path
import struct
import sys
path, start, count = Path(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])
with path.open("rb") as stream:
    mbr = stream.read(512)
if (len(mbr) != 512 or mbr[510:] != b"\x55\xaa"
        or not any(mbr[:440]) or mbr[446] != 0x80 or mbr[450] != 0x81
        or struct.unpack_from("<II", mbr, 454) != (start, count)
        or any(mbr[462:510]) or path.stat().st_size != (start + count) * 512):
    raise SystemExit("Invalid BIOS USB image MBR or partition extent")
PYIMG
# Same-filesystem exclusive publication. A racing or dangling destination
# must fail, rather than replacing an unrelated file.
python3 - "$raw" "$IMG" <<'PYPUBLISH'
import os
import sys
os.link(sys.argv[1], sys.argv[2])
PYPUBLISH
printf 'Experimental BIOS USB installer: %s\n' "$IMG"
printf 'Native USB boot and installation must pass QEMU before physical use.\n'
