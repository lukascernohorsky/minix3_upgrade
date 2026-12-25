#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
qa=releasetools/eee1000h-offline-qa.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
expect()
{
    rc=$1; shift
    actual=0
    sh "$qa" "$@" > "$work/log" 2>&1 || actual=$?
    if test "$actual" -ne "$rc"; then cat "$work/log"; exit 1; fi
}
expect 3 record NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN
expect 3 record PASS PASS PASS NOT_RUN NOT_RUN NOT_RUN NOT_RUN
expect 0 record PASS PASS PASS PASS PASS PASS PASS
grep -F 'does not test hardware' "$work/log"
expect 1 record PASS FAIL NOT_RUN NOT_RUN NOT_RUN NOT_RUN PASS
expect 2 record PASS PASS NOT_RUN PASS NOT_RUN NOT_RUN NOT_RUN
expect 3 record PASS PASS PASS PASS PASS PASS NOT_RUN
expect 2 record NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN PASS
expect 2 record PASS PASS PASS PASS PASS PASS invalid
expect 2 record PASS
printf abc > "$work/minix_x86_usb_bios.img"
printf abc > "$work/minix_x86_usb.img"
digest=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
printf '%s  minix_x86_usb_bios.img\n%s  minix_x86_usb.img\n' "$digest" "$digest" > "$work/manifest"
expect 0 artifact "$work/minix_x86_usb_bios.img" "$work/manifest"
expect 2 artifact "$work/minix_x86_usb.img" "$work/manifest"
echo 'PASS: operator record permits incomplete/failure states, rejects false prerequisites and non-BIOS media'
