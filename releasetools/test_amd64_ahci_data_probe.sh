#!/bin/sh
# Host-only fixture and evidence validation; no device access or QEMU.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cc=${CC:-cc}
"$cc" -std=c17 -Wall -Wextra -Werror -pedantic -O2 releasetools/amd64_ahci_data_probe.c -o "$work/probe"
nonce=0123456789abcdef0123456789abcdef
image=$work/scratch.img
check() { "$work/probe" "$@"; }
reject() {
    if check "$@" > "$work/log" 2>&1 || grep -q '^HOST_AHCI_COMPLETE_IMAGE_VERIFIED$' "$work/log"; then
        echo "Unexpected acceptance: $*" >&2
        exit 1
    fi
}
fresh() { rm -f "$image"; check create "$image" "$nonce"; }
write_markers() {
    printf 'MINIX-AHCI-WRITE-A-%s' "$nonce" | dd of="$image" bs=1 seek=4096 conv=notrunc 2>/dev/null
    printf 'MINIX-AHCI-WRITE-B-%s' "$nonce" | dd of="$image" bs=1 seek=16776704 conv=notrunc 2>/dev/null
}
fresh
check verify-empty "$image" "$nonce"
reject verify "$image" "$nonce"
reject create "$image" "$nonce"
reject verify-empty "$image" fedcba9876543210fedcba9876543210
reject verify-empty "$image" invalid
ln -s "$image" "$work/link"
reject verify-empty "$work/link" "$nonce"
reject create "$work/link" "$nonce"
mkdir "$work/dir"
reject verify-empty "$work/dir" "$nonce"
write_markers
check verify "$image" "$nonce" | grep -Fxq 'HOST_AHCI_COMPLETE_IMAGE_VERIFIED'
reject verify-empty "$image" "$nonce"
printf X | dd of="$image" bs=1 seek=9000 conv=notrunc 2>/dev/null
reject verify "$image" "$nonce"
fresh; write_markers
printf X | dd of="$image" bs=1 seek=16777215 conv=notrunc 2>/dev/null
reject verify "$image" "$nonce"
fresh; write_markers
printf X | dd of="$image" bs=1 seek=0 conv=notrunc 2>/dev/null
reject verify "$image" "$nonce"
fresh; write_markers
printf X >> "$image"
reject verify "$image" "$nonce"
echo 'PASS: exclusive regular scratch fixture, exact 16 MiB image verification and ordinary mismatch controls (not a SATA test)'
