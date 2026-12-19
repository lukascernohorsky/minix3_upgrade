#!/bin/sh
# Execute the production GPT setup helpers on disposable regular images.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cc -D_POSIX_C_SOURCE=200809L -std=c99 -Wall -Wextra -Werror -Iminix/include \
    minix/commands/gptsetup/gptsetup.c -o "$work/gptsetup"
export PATH="$work:$PATH"
sed -n '/^uefi_gpt_initial()/,/^)/p' minix/commands/setup/setup.sh > "$work/initial"
sed -n '/^uefi_gpt_minors()/,/^)/p' minix/commands/setup/setup.sh > "$work/minors"
sed -n '/^uefi_gpt_create()/,/^)/p' minix/commands/setup/setup.sh > "$work/create"
. "$work/initial"
. "$work/minors"
. "$work/create"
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
test "$(od -An -v -tu1 -j 510 -N 2 "$uefi_disk" | tr -d '[:space:]')" = 00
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
# 3 TiB planning exists in the writer, but no unverified large guest MFS
# filesystem is created by setup.
truncate -s 3T "$uefi_disk"
if uefi_gpt_initial; then exit 1; fi
echo 'GPT setup plan/confirmation/minor fixtures passed'
