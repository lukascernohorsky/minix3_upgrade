#!/bin/sh
# Read-only verification of the released raw BIOS and UEFI USB profiles.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 RAW_USB_IMAGE SHA256SUMS.raw" >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
case "${1##*/}" in
    minix_x86_usb_bios.img) layout=verify_minix_bios_usb_layout.sh ;;
    minix_x86_usb.img) layout=verify_minix_uefi_usb_layout.sh ;;
    *) echo 'Expected a released BIOS or UEFI raw USB image' >&2; exit 2 ;;
esac
sh "$root/verify_minix_artifact.sh" "$@"
exec sh "$root/$layout" "$1"
