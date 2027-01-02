#!/bin/sh
# Exercise real media builder refusals before any FAT or ISO is generated.
set -eu
[ "$#" = 5 ] || exit 2
makefs=$(realpath "$1"); efi=$(realpath "$2"); kernel=$(realpath "$3")
services=$(realpath "$4"); init=$(realpath "$5")
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
builder=releasetools/build_amd64_dev_media.sh
reject() {
    label=$1; shift
    if sh "$builder" "$makefs" "$@" usb > "$work/log" 2>&1; then
        echo "Invalid media accepted: $label" >&2; exit 1
    fi
    echo "PASS: development media rejects $label"
}
mkdir "$work/existing"
printf 'preserve\n' > "$work/existing/sentinel"
reject 'existing output directory' "$efi" "$kernel" "$services" "$init" "$work/existing"
test "$(cat "$work/existing/sentinel")" = preserve
test "$(find "$work/existing" -type f | wc -l)" -eq 1
reject 'non-ELF kernel' "$efi" "$efi" "$services" "$init" "$work/wrong-kernel"
test ! -e "$work/wrong-kernel"
ln -s "$efi" "$work/link.efi"
reject 'symbolic-link EFI input' "$work/link.efi" "$kernel" "$services" "$init" "$work/link"
test ! -e "$work/link"
mkdir "$work/services"
cp "$services/"*.elf "$services/SHA256SUMS" "$work/services/"
printf 'X' | dd of="$work/services/rs.elf" bs=1 count=1 conv=notrunc 2>/dev/null
reject 'stale service digest' "$efi" "$kernel" "$work/services" "$init" "$work/stale"
test ! -e "$work/stale"
cp "$services/rs.elf" "$work/services/rs.elf"
cp "$services/rs.elf" "$work/services/ds.elf"
(cd "$work/services" && sha256sum vm-boot.elf rs.elf pm.elf vfs.elf ds.elf sched.elf mib.elf pfs.elf mfs.elf memory.elf tty.elf > SHA256SUMS)
reject 'duplicated boot images even with matching digests' "$efi" "$kernel" "$work/services" "$init" "$work/dup"
test ! -e "$work/dup"
