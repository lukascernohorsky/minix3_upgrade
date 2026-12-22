#!/bin/sh
# Execute the production GPT setup helpers on disposable regular images.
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
# Test the production parser using ProcFS-format data, without mounting
# anything on the host. Missing, empty or rootless tables must fail closed.
sed -n '/^setup_mount_table()/,/^)/p' minix/commands/setup/setup.sh > "$work/mount-helper"
. "$work/mount-helper"
table=$work/mounts
if setup_mount_table /dev/c0d0 "$table"; then exit 1; fi
: > "$table"
if setup_mount_table /dev/c0d0 "$table"; then exit 1; fi
printf '%s\n' '/dev/c0d1p0 on /usr type mfs (rw)' > "$table"
if setup_mount_table /dev/c0d0 "$table"; then exit 1; fi
printf '%s\n' 'bootramdisk on / type mfs (rw)' >> "$table"
test -z "$(setup_mount_table /dev/c0d0 "$table")"
for dev in /dev/c0d0 /dev/c0d0p0 /dev/c0d0p0s2; do
    printf '%s\n' "$dev on /mnt type mfs (rw)" >> "$table"
done
test "$(setup_mount_table /dev/c0d0 "$table" | wc -l)" -eq 3
cc -D_POSIX_C_SOURCE=200809L -std=c99 -Wall -Wextra -Werror -Iminix/include \
    minix/commands/gptsetup/gptsetup.c -o "$work/gptsetup"
export PATH="$work:$PATH"
sed -n '/^uefi_gpt_initial()/,/^)/p' minix/commands/setup/setup.sh > "$work/initial"
sed -n '/^uefi_gpt_minors()/,/^)/p' minix/commands/setup/setup.sh > "$work/minors"
sed -n '/^uefi_gpt_create()/,/^)/p' minix/commands/setup/setup.sh > "$work/create"
. "$work/initial"
. "$work/minors"
. "$work/create"
sed -n '/^uefi_compare_region()/,/^}/p; /^uefi_gpt_existing()/,/^)/p; /^uefi_gpt_snapshot()/,/^)/p; /^uefi_gpt_unchanged()/,/^)/p; /^uefi_gpt_reinstall_ready()/,/^)/p' minix/commands/setup/setup.sh > "$work/reinstall"
. "$work/reinstall"
if ! stat -f %z "$work/create" >/dev/null 2>&1; then
    stat() { command stat -c %s "$3"; }
fi
ROOTMB=128
ROOTSECTS=262144
TOTALMB=256
uefi_esp_sectors=131072
gpt_home_mb=64
homesize=131072
uefi_disk=$work/disk
mounted=no
badminor=no
uefi_disk_is_unmounted() { [ "$mounted" = no ]; }
devsize() {
    case "$1" in
        "$uefi_disk") echo "$(( $(wc -c < "$uefi_disk") / 512 ))" ;;
        "$uefi_disk"p[0-3])
            info=$(gptsetup inspect "$uefi_disk") || return 1
            slot=${1##*p}
            set -- $info
            shift "$slot"
            if [ "$badminor" = yes ] && [ "$slot" = 3 ]; then echo 1
            else echo "$1"; fi ;;
        *) return 1 ;;
    esac
}
truncate -s 512M "$uefi_disk"
initial=$(uefi_gpt_initial)
test "$initial" = 913408
test "$(od -An -v -tx1 -j 510 -N 2 "$uefi_disk" | tr -d '[:space:]')" = 0000
if printf 'wrong\n' | uefi_gpt_create; then exit 1; fi
if gptsetup inspect "$uefi_disk"; then exit 1; fi
mounted=yes
if printf '%s\n' "$uefi_disk" | uefi_gpt_create; then exit 1; fi
mounted=no
printf '%s\n' "$uefi_disk" | uefi_gpt_create
set -- $(gptsetup inspect "$uefi_disk")
test "$1 $2 $3" = "131072 262144 131072"
uefi_gpt_minors "$uefi_disk" "$1" "$2" "$3" "$4"
badminor=yes
if uefi_gpt_minors "$uefi_disk" "$1" "$2" "$3" "$4"; then exit 1; fi
badminor=no
# Creation on a valid existing disk must refuse without changing identity.
before=$(gptsetup inspect "$uefi_disk")
if printf '%s\n' "$uefi_disk" | uefi_gpt_create; then exit 1; fi
test "$before" = "$(gptsetup inspect "$uefi_disk")"
# GPT reinstall must validate the original profile and all GPT metadata.
USRKB=$((128*1024))
uefi_backup_dir=$work/backup
mkdir "$uefi_backup_dir"
python3 - "${uefi_disk}p0" <<'FAT'
import pathlib, sys
esp = bytearray(512)
esp[82:90] = b'FAT32   '
esp[510:512] = b'\x55\xaa'
pathlib.Path(sys.argv[1]).write_bytes(esp)
FAT
uefi_gpt_original=$(uefi_gpt_existing "$uefi_disk" "$uefi_backup_dir")
test "$uefi_gpt_original" = "$before"
uefi_gpt_snapshot "$uefi_disk" "$uefi_backup_dir"
uefi_gpt_reinstall_ready
# Even a complete stream with a late read error cannot verify either GPT.
for failed_skip in 0 $((512*1024*1024/512-2048)); do
    dd() {
        command dd "$@" || return 1
        case " $* " in *" skip=$failed_skip "*) return 1 ;; esac
    }
    if uefi_gpt_unchanged "$uefi_disk" "$uefi_backup_dir"; then exit 1; fi
    unset -f dd
done
mounted=yes
if uefi_gpt_reinstall_ready; then exit 1; fi
mounted=no
badminor=yes
if uefi_gpt_reinstall_ready; then exit 1; fi
badminor=no
# A larger distribution cannot be installed into insufficient /usr.
oldusr=$USRKB
USRKB=$((512*1024))
if uefi_gpt_reinstall_ready; then exit 1; fi
USRKB=$oldusr
# Correct geometry alone cannot validate a modified disk identity:
# alter an unused byte in the protective MBR, outside the signature.
printf '\001' | dd of="$uefi_disk" bs=1 seek=100 conv=notrunc 2>/dev/null
test "$(gptsetup inspect "$uefi_disk")" = "$before"
if uefi_gpt_reinstall_ready; then exit 1; fi
printf '\000' | dd of="$uefi_disk" bs=1 seek=100 conv=notrunc 2>/dev/null
uefi_gpt_reinstall_ready
# Backup GPT metadata changes must also be detected.
printf '\001' | dd of="$uefi_disk" bs=1 seek="$((512*1024*1024-1024*1024))" conv=notrunc 2>/dev/null
if uefi_gpt_reinstall_ready; then exit 1; fi
printf '\000' | dd of="$uefi_disk" bs=1 seek="$((512*1024*1024-1024*1024))" conv=notrunc 2>/dev/null
uefi_gpt_reinstall_ready
# Missing FAT32 signature: refusal before any mkfs.
printf '\000' | dd of="${uefi_disk}p0" bs=1 seek=82 conv=notrunc 2>/dev/null
if uefi_gpt_reinstall_ready; then exit 1; fi
printf F | dd of="${uefi_disk}p0" bs=1 seek=82 conv=notrunc 2>/dev/null
uefi_gpt_reinstall_ready
test "$before" = "$(gptsetup inspect "$uefi_disk")"
# 3 TiB planning exists in the writer, but no unverified large guest MFS
# filesystem is created by setup.
truncate -s 3T "$uefi_disk"
if uefi_gpt_initial; then exit 1; fi
echo 'GPT setup plan/confirmation/minor/reinstall fixtures passed'
