#!/bin/sh
# Produce a separate UEFI-only installation ISO from the native BIOS ISO.
# The original ISO is never modified. The El Torito FAT image supplies
# the EFI application and the real release kernel/modules.
# A separate FAT32 payload is for a fresh target ESP, never for CD boot.
set -eu
if [ "$#" -ne 4 ]; then
    echo "usage: $0 base.iso output.iso kernel-dir nbmakefs" >&2
    exit 2
fi
base=$1
output=$2
kernel=$3
makefs=$4
test -f "$base"
test ! -e "$output"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
sh releasetools/build_minix_efi.sh "$tmp/bootx64.efi" cd
python3 releasetools/prepare_esp.py --profile cd --bootx64 "$tmp/bootx64.efi" \
    --kernel-dir "$kernel" --output "$tmp/tree"
# Keep the FAT image below the El Torito 16-bit sector-count limit.
"$makefs" -t msdos -s 32505856 -o "F=16,c=4" "$tmp/efi.img" "$tmp/tree"
test "$(wc -c < "$tmp/efi.img")" -eq 32505856
# setup creates a nested root (p0s0), unlike the prebuilt HDD image (p0).
sh releasetools/build_minix_efi.sh "$tmp/installedx64.efi" installed
python3 releasetools/prepare_esp.py --profile installed --bootx64 "$tmp/installedx64.efi" \
    --kernel-dir "$kernel" --output "$tmp/install-tree"
"$makefs" -t msdos -s 67108864 -o "F=32,c=1" "$tmp/uefi-esp.img" "$tmp/install-tree"
test "$(wc -c < "$tmp/uefi-esp.img")" -eq 67108864
# makefs stores the release sets below /usr/i386; /i386 is a Rock Ridge
# symlink. Mapping through /i386 would replace it with a directory.
install_payload=/usr/i386/binary/uefi-esp.img
xorriso -abort_on FAILURE -indev "$base" -outdev "$tmp/output.iso" \
    -boot_image any discard -map "$tmp/efi.img" /efi-boot.img \
    -map "$tmp/uefi-esp.img" "$install_payload" \
    -boot_image any efi_path=/efi-boot.img -commit -end
xorriso -indev "$tmp/output.iso" -report_el_torito plain > "$tmp/catalog.txt" 2>&1
cat "$tmp/catalog.txt"
grep -Eq 'El Torito boot img.*UEFI.* y .*none' "$tmp/catalog.txt"
# Verify the separately mapped installer payload survived ISO mastering.
xorriso -abort_on FAILURE -osirrox on -indev "$tmp/output.iso" \
    -extract /i386 "$tmp/arch-link" \
    -extract "$install_payload" "$tmp/extracted-esp.img"
test -L "$tmp/arch-link"
test "$(readlink "$tmp/arch-link")" = usr/i386
cmp "$tmp/uefi-esp.img" "$tmp/extracted-esp.img"
test -s "$tmp/output.iso"
mv "$tmp/output.iso" "$output"
