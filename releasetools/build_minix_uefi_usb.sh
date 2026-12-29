#!/usr/bin/env bash
# Build a USB-only installer: hand a RAM-root memory service to MINIX
# so the guest does not need a USB controller driver after EFI exits.
set -euo pipefail

if (( $# != 3 )); then
    echo "usage: $0 uefi-install.iso output.img cross-tools-bin" >&2
    exit 2
fi
iso=$(realpath "$1")
out=$(realpath -m "$2")
CROSS_TOOLS=$(realpath "$3")
test -f "$iso"
test ! -e "$out"
# Optional, exact installed ESP sidecar for artifact consumers. It must
# name a new file, not the USB output or an existing file.
if [[ -n ${MINIX_TEST_INSTALLED_ESP:-} ]]; then
    test ! -L "$MINIX_TEST_INSTALLED_ESP"
    MINIX_TEST_INSTALLED_ESP=$(realpath -m "$MINIX_TEST_INSTALLED_ESP")
    test "$MINIX_TEST_INSTALLED_ESP" != "$out"
    test ! -e "$MINIX_TEST_INSTALLED_ESP"
    test ! -L "$MINIX_TEST_INSTALLED_ESP"
fi
export MINIX_EFI_CONSOLE=${MINIX_EFI_CONSOLE:-auto}
set -- # The shared helper must not parse this script's three operands.
ARCH=i386
OBJ=$(realpath ../obj.i386)
TOOLCHAIN_TRIPLET=i586-elf32-minix-
SETS=minix-base
BUNDLE_SETS=1
# Consume the cross tools and release already built by the caller.
CREATE_IMAGE_ONLY=1
WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT
. releasetools/image.defaults
. releasetools/image.functions

build_workdir "$SETS"
workdir_add_ramdisk_files
cp releasetools/release/cd/etc/issue "$ROOT_DIR/etc/issue"
add_file_spec etc/issue extra.cdfiles
# Keep the USB-specific RAM service out of the SSD's normal installed ESP.
payload=usr/i386/binary/uefi-esp.img
case $MINIX_EFI_CONSOLE in
    serial)
        xorriso -abort_on FAILURE -osirrox on -indev "$iso" -extract "/$payload" "$ROOT_DIR/$payload"
        ;;
    display|auto)
        # Match the USB console on the installed disk, but use the normal
        # storage-root modules rather than the enlarged USB memory service.
        sh releasetools/build_minix_efi.sh "$WORK_DIR/installedx64.efi" installed
        python3 releasetools/prepare_esp.py --profile installed \
            --bootx64 "$WORK_DIR/installedx64.efi" --kernel-dir "$MODDIR" \
            --output "$WORK_DIR/install-tree"
        "$CROSS_TOOLS/nbmakefs" -t msdos -s 67108864 -o "F=32,c=1" \
            "$ROOT_DIR/$payload" "$WORK_DIR/install-tree"
        # Optional CI sidecar: test the exact embedded ESP on the freshly
        # installed disposable SATA root, without a second 5-minute copy.
        if [[ -n ${MINIX_TEST_DISPLAY_ESP:-} ]]; then
            cp -n "$ROOT_DIR/$payload" "$MINIX_TEST_DISPLAY_ESP"
            cmp "$ROOT_DIR/$payload" "$MINIX_TEST_DISPLAY_ESP"
        fi
        ;;
    *) echo "Invalid EFI console profile: $MINIX_EFI_CONSOLE" >&2; exit 2 ;;
esac
test "$(wc -c < "$ROOT_DIR/$payload")" -eq 67108864
add_file_spec "$payload" extra.sets
create_input_spec
create_protos ""
cp -L "$MODDIR/kernel" "$MODDIR"/mod[0-9][0-9]_* "$WORK_DIR/"
# Keep a full 64 MiB ESP backup and separate scratch space in RAM.
create_ramdisk_image "" $((96 * 1024 * 1024))
ram_module="$WORK_DIR/mod06_memory"
test "$(wc -c < "$ram_module")" -le $((896 * 1024 * 1024))
sh releasetools/build_minix_efi.sh "$WORK_DIR/bootx64.efi" usb
python3 releasetools/prepare_esp.py --profile usb --bootx64 "$WORK_DIR/bootx64.efi" \
    --kernel-dir "$WORK_DIR" --output "$WORK_DIR/esp"
bytes=$(du -sb "$WORK_DIR/esp" | cut -f1)
fat_size=$(( ((bytes + 1048575) / 1048576 + 64) * 1048576 ))
"$CROSS_TOOLS/nbmakefs" -t msdos -s "$fat_size" -o "F=32,c=8,hidden_sectors=2048" \
    "$WORK_DIR/usb-fat.img" "$WORK_DIR/esp"
# 1 MiB-aligned FAT32 ESP in an MBR disk image, with no legacy boot code.
python3 - "$WORK_DIR/usb-fat.img" "$WORK_DIR/usb.img" <<'PYIMG'
from pathlib import Path
import shutil
import struct
import sys
fat, output = map(Path, sys.argv[1:])
sectors, tail = divmod(fat.stat().st_size, 512)
assert not tail and 0 < sectors < 2**32 - 2048
mbr = bytearray(512)
struct.pack_into("<B3sB3sII", mbr, 446, 0, b"\xfe\xff\xff", 0xef,
                 b"\xfe\xff\xff", 2048, sectors)
mbr[510:] = b"\x55\xaa"
with fat.open("rb") as src, output.open("xb") as dst:
    bpb = src.read(512)
    assert bpb[82:90] == b"FAT32   " and bpb[510:] == b"\x55\xaa"
    assert struct.unpack_from("<I", bpb, 28)[0] == 2048
    src.seek(0)
    dst.write(mbr)
    dst.seek(2048 * 512)
    shutil.copyfileobj(src, dst, 1024 * 1024)
PYIMG
mv "$WORK_DIR/usb.img" "$out"
# The same checked file is a member of the RAM-root filesystem generated
# above and is what setup -E copies to SATA. Never regenerate an oracle from
# the ISO when the USB console profile selected a different payload.
if [[ -n ${MINIX_TEST_INSTALLED_ESP:-} ]]; then
    cp -n "$ROOT_DIR/$payload" "$MINIX_TEST_INSTALLED_ESP"
    cmp "$ROOT_DIR/$payload" "$MINIX_TEST_INSTALLED_ESP"
fi
