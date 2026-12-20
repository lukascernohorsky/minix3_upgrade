#!/bin/sh
# Exercise production layout checking, ESP update and rollback on regular files.
set -eu
# Match NetBSD od's decimal formatting even on GNU hosts. Its unsigned
# one-byte format emits 000, 085, etc. rather than unpadded integers.
od()
{
    case " $* " in
        *' -tu1 '*)
            values=$(command od "$@") || return 1
            printf '%s\n' "$values" | awk '{for (i=1; i<=NF; i++) printf " %03d", $i; print ""}'
            ;;
        *) command od "$@" ;;
    esac
}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed -n '/^uefi_existing_layout()/,/^)/p; /^uefi_readback()/,/^}/p; /^uefi_write_payload()/,/^}/p' minix/commands/setup/setup.sh > "$work/helpers"
. "$work/helpers"
uefi_esp_sectors=131072
uefi_esp_blocks=1
mkdir "$work/tmp"
if ! stat -f %z "$work/helpers" >/dev/null 2>&1; then
    stat() { command stat -c %s "$3"; }
fi
devsize() {
    case "$1" in
      *p0) echo 4096 ;;
      *p1) echo 131072 ;;
      *) echo 262144 ;;
    esac
}
python3 - "$work" <<'PY'
import pathlib, struct, sys
p=pathlib.Path(sys.argv[1])
m=bytearray(512); m[440:444]=b'BOOT'
struct.pack_into('<B3xB3xII',m,446,128,129,2048,4096)
struct.pack_into('<B3xB3xII',m,462,0,239,6144,131072)
m[510:]=b'\x55\xaa'
(p/'disk').write_bytes(m)
esp=bytearray(65536); esp[82:90]=b'FAT32   '; esp[510:512]=b'\x55\xaa'
(p/'diskp1').write_bytes(esp)
(p/'backup').write_bytes(esp)
esp[1024]=1
(p/'new').write_bytes(esp)
PY
uefi_existing_layout "$work/disk" "$work/tmp"
cp "$work/disk" "$work/original"
printf '\001' | dd of="$work/disk" bs=1 seek=478 conv=notrunc 2>/dev/null
if uefi_existing_layout "$work/disk" "$work/tmp"; then exit 1; fi
cp "$work/original" "$work/disk"
uefi_write_payload "$work/diskp1" "$work/new" "$work/backup"
cmp "$work/diskp1" "$work/new"
cmp "$work/disk" "$work/original"
# Inject a corrupt write on the first attempt only; the fallback must restore
# the prior bytes but return a nonzero result.
cp "$work/backup" "$work/diskp1"
dd() {
    case "$*" in
      *"if=$work/new"*) command dd if=/dev/zero of="$work/diskp1" bs=65536 count=1 2>/dev/null ;;
      *) command dd "$@" ;;
    esac
}
if uefi_write_payload "$work/diskp1" "$work/new" "$work/backup"; then exit 1; fi
cmp "$work/diskp1" "$work/backup"
echo 'EFI upgrade fixtures passed'
