#!/bin/sh
# Compare the actual embedded imgrd with the checked filesystem.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 MEMORY_ELF IMGRD_MFS" >&2; exit 2; }
export LC_ALL=C
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
"${NM:-nm}" -P "$1" > "$work/symbols"
"${OBJDUMP:-objdump}" -h "$1" > "$work/sections"
start=$(awk '$1=="_binary_imgrd_mfs_start" && $2=="D"{print "0x"$3}' "$work/symbols")
end=$(awk '$1=="_binary_imgrd_mfs_end" && $2=="D"{print "0x"$3}' "$work/symbols")
base=$(awk '$2==".data"{print "0x"$4}' "$work/sections")
test -n "$start" && test -n "$end" && test -n "$base" || exit 1
test "$((end-start))" -eq "$(wc -c < "$2")"
test "$((start))" -ge "$((base))"
"${OBJCOPY:-objcopy}" --dump-section ".data=$work/data" "$1" "$work/copy"
# Avoid one system call per byte of an entire multi-megabyte root.
# cmp against the size-checked image also catches short input.
tail -c "+$((start-base+1))" "$work/data" > "$work/suffix"
head -c "$((end-start))" "$work/suffix" > "$work/embedded"
cmp "$work/embedded" "$2"
echo 'PASS: embedded memory.elf ramdisk matches checked MFS'
