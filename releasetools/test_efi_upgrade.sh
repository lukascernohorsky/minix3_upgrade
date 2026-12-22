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
sed -n '/^uefi_compare_region()/,/^}/p; /^uefi_disk_is_empty()/,/^}/p; /^uefi_existing_layout()/,/^)/p; /^uefi_mbr_reinstall_ready()/,/^)/p; /^uefi_readback()/,/^}/p; /^uefi_write_payload()/,/^}/p' minix/commands/setup/setup.sh > "$work/helpers"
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
cp "$work/tmp/mbr" "$work/tmp/mbr-original"
uefi_disk=$work/disk
uefi_backup_dir=$work/tmp
mounted=no
uefi_disk_is_unmounted() { [ "$mounted" = no ]; }
uefi_mbr_reinstall_ready
mounted=yes
if uefi_mbr_reinstall_ready; then exit 1; fi
mounted=no
# Same valid layout but changed disk signature: refuse a different MBR.
printf '\002' | dd of="$work/disk" bs=1 seek=440 conv=notrunc 2>/dev/null
uefi_existing_layout "$work/disk" "$work/tmp"
if uefi_mbr_reinstall_ready; then exit 1; fi
cp "$work/original" "$work/disk"
printf '\001' | dd of="$work/disk" bs=1 seek=478 conv=notrunc 2>/dev/null
if uefi_existing_layout "$work/disk" "$work/tmp"; then exit 1; fi
cp "$work/original" "$work/disk"
uefi_mbr_reinstall_ready
# Both blank metadata regions must be readable, including the final one.
(
    uefi_disk=$work/blank
    uefi_disk_sectors=512
    uefi_zero=$work/zero
    truncate -s 262144 "$uefi_disk"
    truncate -s 65536 "$uefi_zero"
    uefi_disk_is_empty
    dd() {
        command dd "$@" || return 1
        case "$*" in *skip=384*) return 1 ;; esac
    }
    if uefi_disk_is_empty; then exit 1; fi
    unset -f dd
    printf x | command dd of="$uefi_disk" bs=1 seek=262143 conv=notrunc 2>/dev/null
    if uefi_disk_is_empty; then exit 1; fi
)
uefi_write_payload "$work/diskp1" "$work/new" "$work/backup"
cmp "$work/diskp1" "$work/new"
cmp "$work/disk" "$work/original"

# Reject wrong payload size and mismatched or truncated backup without writes.
cp "$work/backup" "$work/diskp1"
command dd if="$work/new" of="$work/short" bs=512 count=1 2>/dev/null
cp "$work/new" "$work/long"
printf x >> "$work/long"
for invalid in "$work/short" "$work/long"; do
    if uefi_write_payload "$work/diskp1" "$invalid" ""; then exit 1; fi
    cmp "$work/diskp1" "$work/backup"
done
for invalid in "$work/short" "$work/new"; do
    if uefi_write_payload "$work/diskp1" "$work/new" "$invalid"; then exit 1; fi
    cmp "$work/diskp1" "$work/backup"
done

# A dd error with a complete matching byte stream must still fail closed.
dd() {
    command dd "$@" || return 1
    return 1
}
if uefi_readback "$work/diskp1" "$work/backup"; then exit 1; fi
if uefi_write_payload "$work/diskp1" "$work/new" "$work/backup"; then exit 1; fi
cmp "$work/diskp1" "$work/backup"
unset -f dd

# Inject a corrupt write on the first attempt only; the fallback must restore
# the prior bytes but return a nonzero result.
dd() {
    case "$*" in
      *"if=$work/new"*) command dd if=/dev/zero of="$work/diskp1" bs=65536 count=1 2>/dev/null ;;
      *) command dd "$@" ;;
    esac
}
if uefi_write_payload "$work/diskp1" "$work/new" "$work/backup"; then exit 1; fi
cmp "$work/diskp1" "$work/backup"
unset -f dd

# A failed restoration must not report success or claim the ESP was restored.
dd() {
    case "$*" in
      *"if=$work/new"*|*"if=$work/backup"*"of=$work/diskp1"*)
        command dd if=/dev/zero of="$work/diskp1" bs=65536 count=1 2>/dev/null
        return 1 ;;
      *) command dd "$@" ;;
    esac
}
if uefi_write_payload "$work/diskp1" "$work/new" "$work/backup" 2>"$work/error"; then exit 1; fi
grep -q 'EFI rollback failed' "$work/error"
if grep -q 'Original EFI partition restored' "$work/error"; then exit 1; fi
unset -f dd
echo 'EFI upgrade fixtures passed'
