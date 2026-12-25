#!/bin/sh
# Offline verification of named raw installation images, never a device.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 RAW_IMAGE SHA256SUMS.raw" >&2; exit 2; }
image=$1
manifest=$2
test -f "$image" && test -r "$image" && test -f "$manifest" && test -r "$manifest" ||
    { echo "Expected readable regular files" >&2; exit 2; }
name=${image##*/}
case "$name" in
    minix_x86_usb_bios.img|minix_x86_usb.img|minix_x86.img|minix_x86.iso|minix_x86_uefi.iso) ;;
    *) echo "Unknown raw artifact: $name" >&2; exit 2;;
esac
expected=$(LC_ALL=C awk -v file="$name" '
    NF == 2 && $2 == file {
        if (length($1)!=64 || $1 !~ /^[0-9A-Fa-f]+$/) bad=1
        else {digest=tolower($1); count++}
    }
    END {if(bad || count!=1) exit 1; print digest}' < "$manifest") ||
    { echo "Manifest must contain one valid checksum for $name" >&2; exit 1; }
if command -v sha256sum >/dev/null 2>&1; then
    actual=$(sha256sum < "$image") || exit 1
    actual=${actual%% *}
elif command -v sha256 >/dev/null 2>&1; then
    actual=$(sha256 -q < "$image") || exit 1
elif command -v shasum >/dev/null 2>&1; then
    actual=$(shasum -a 256 < "$image") || exit 1
    actual=${actual%% *}
else
    echo "No SHA-256 utility found" >&2; exit 2
fi
test "$actual" = "$expected" || { echo "SHA-256 mismatch: $name" >&2; exit 1; }
printf 'PASS: SHA-256 verified for %s\n' "$name"
