#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
img="$work/minix_x86_usb_bios.img"
man="$work/SHA256SUMS.raw"
digest=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
printf abc > "$img"
printf '%s  minix_x86_usb_bios.img\n' "$digest" > "$man"
verify() { sh releasetools/verify_minix_artifact.sh "$@" >/dev/null 2>&1; }
verify "$img" "$man"
printf '%s  minix_x86_usb.img\n' "$digest" >> "$man"
verify "$img" "$man"
printf abcd > "$img"
if verify "$img" "$man"; then exit 1; fi
printf abc > "$img"
printf '%s  minix_x86_usb_bios.img\n' "$digest" >> "$man"
if verify "$img" "$man"; then exit 1; fi
printf 'invalid  minix_x86_usb_bios.img\n' > "$man"
if verify "$img" "$man"; then exit 1; fi
printf '%s  minix_x86_usb.img\n' "$digest" > "$man"
if verify "$img" "$man"; then exit 1; fi
printf '%s  minix_x86_usb_bios.img\n' "$digest" > "$man"
cp "$img" "$work/other.img"
if verify "$work/other.img" "$man"; then exit 1; fi
if verify "$work" "$man"; then exit 1; fi
echo 'PASS: regular raw artifacts, exact filename, digest mismatch, duplicates, malformed and unknown names'
