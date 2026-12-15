#!/bin/sh
# Build an ESP using the existing NetBSD makefs host tool.
# The caller supplies already built native EFI binaries and boot.cfg.
set -eu

if [ "$#" -lt 5 ] || [ "$#" -gt 6 ]; then
    echo "usage: $0 nbmakefs hdd|iso output BOOTX64.EFI boot.cfg [BOOTIA32.EFI]" >&2
    exit 2
fi
makefs=$1
media=$2
output=$3
loader=$4
config=$5
ia32=${6:-}
case "$media" in
    hdd) size=67108864; fat=32; spc=1 ;;
    iso) size=16777216; fat=16; spc=2 ;;
    *) echo "Invalid EFI media type: $media" >&2; exit 2 ;;
esac
[ -x "$makefs" ] && [ -f "$loader" ] && [ -s "$loader" ] &&
    [ -f "$config" ] && [ -s "$config" ] || {
    echo "Missing native EFI loader, configuration or makefs" >&2
    exit 1
}
if [ -n "$ia32" ] && { [ ! -f "$ia32" ] || [ ! -s "$ia32" ]; }; then
    echo "Missing IA32 EFI loader" >&2
    exit 1
fi
# Stage next to the destination so publication is an atomic rename.
case "$output" in /*) ;; *) output=$PWD/$output ;; esac
[ ! -d "$output" ] || exit 1
tmp=$(mktemp -d "$(dirname "$output")/.minix-esp.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$tmp/root/EFI/BOOT" "$tmp/root/EFI/NetBSD"
cp "$loader" "$tmp/root/EFI/BOOT/BOOTX64.EFI"
cp "$config" "$tmp/root/EFI/NetBSD/boot.cfg"
if [ -n "$ia32" ]; then
    cp "$ia32" "$tmp/root/EFI/BOOT/BOOTIA32.EFI"
fi
"$makefs" -t msdos -S 512 -s "$size" \
    -o "fat_type=$fat,sectors_per_cluster=$spc,volume_label=MINIXEFI,hidden_sectors=0" \
    "$tmp/esp.img" "$tmp/root"
[ "$(wc -c < "$tmp/esp.img")" -eq "$size" ] || {
    echo "Unexpected ESP image size" >&2
    exit 1
}
# Size alone cannot distinguish a valid filesystem from a failed formatter.
signature=$(od -An -tx1 -j 510 -N 2 "$tmp/esp.img" | tr -d '[:space:]')
[ "$signature" = 55aa ] || {
    echo "Missing FAT boot sector signature" >&2
    exit 1
}
mv -f "$tmp/esp.img" "$output"
