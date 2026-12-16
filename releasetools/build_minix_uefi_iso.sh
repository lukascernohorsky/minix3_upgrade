#!/bin/sh
# Produce a separate UEFI-only installation ISO from the native BIOS ISO.
# The original ISO is never modified. The El Torito FAT image supplies
# the EFI application and the real release kernel/modules.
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
xorriso -abort_on FAILURE -indev "$base" -outdev "$tmp/output.iso" \
    -boot_image any discard -map "$tmp/efi.img" /efi-boot.img \
    -boot_image any efi_path=/efi-boot.img -commit -end
xorriso -indev "$tmp/output.iso" -report_el_torito plain > "$tmp/catalog.txt" 2>&1
cat "$tmp/catalog.txt"
grep -Eq 'El Torito boot img.*UEFI.* y .*none' "$tmp/catalog.txt"
test -s "$tmp/output.iso"
mv "$tmp/output.iso" "$output"
