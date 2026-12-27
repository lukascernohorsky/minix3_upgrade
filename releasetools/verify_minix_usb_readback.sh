#!/bin/sh
# Compare a previously captured regular-file USB readback against a
# checksum- and layout-verified raw installer. No device I/O or writes.
set -eu
[ "$#" -eq 3 ] || { echo "usage: $0 RAW_USB_IMAGE SHA256SUMS.raw READBACK_FILE" >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
image=$1
manifest=$2
readback=$3
[ -f "$image" ] && [ -r "$image" ] && [ -f "$readback" ] && [ -r "$readback" ] || {
    echo 'Expected two readable regular image files, not devices' >&2; exit 2;
}
[ ! "$image" -ef "$readback" ] || {
    echo 'The readback must be a different file from the source image' >&2; exit 2;
}
sh "$root/verify_minix_usb_artifact.sh" "$image" "$manifest"
# wc is checked before stripping its portable whitespace padding.
size=$(LC_ALL=C wc -c < "$image") || exit 1
size=$(printf '%s\n' "$size" | LC_ALL=C tr -d '[:space:]')
case "$size" in ''|*[!0-9]*) exit 1;; esac
[ "$size" -gt 0 ] || exit 1
# Stream only the image-length prefix; never allocate another full-size
# image or compare unused capacity beyond it. Check both reader and cmp
# statuses independently instead of trusting the last pipeline status.
command -v head >/dev/null 2>&1 && command -v cmp >/dev/null 2>&1 || exit 2
work=$(mktemp -d)
reader=
cleanup()
{
    if [ -n "$reader" ]; then
        kill "$reader" 2>/dev/null || :
        wait "$reader" 2>/dev/null || :
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkfifo "$work/prefix"
head -c "$size" > "$work/prefix" < "$readback" &
reader=$!
rc=0
cmp -s "$work/prefix" "$image" || rc=$?
if [ "$rc" -ne 0 ]; then
    echo 'USB readback prefix differs, is truncated or cannot be compared' >&2
    exit 1
fi
rc=0
wait "$reader" || rc=$?
reader=
[ "$rc" -eq 0 ] || { echo 'USB readback reader failed' >&2; exit 1; }
printf 'PASS: captured readback matches all %s image bytes (trailing bytes ignored)\n' "$size"
