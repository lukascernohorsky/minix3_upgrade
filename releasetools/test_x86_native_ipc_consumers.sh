#!/bin/sh
# Actual production common libc/libsys IPC clients. Objects are not
# linked to a target transport or executed; real provider imports remain.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
x86_archive_check_input "$headers"
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    count=0
    for source in minix/lib/libsys/sys_getsig.c minix/lib/libsys/sys_setalarm.c \
        minix/lib/libsys/sys_sigsend.c minix/lib/libsys/sys_sigreturn.c \
        minix/lib/libc/sys/mmap.c minix/lib/libc/sys/clock_gettime.c \
        minix/lib/libc/sys/sem.c minix/lib/libc/sys/gettimeofday.c \
        minix/lib/libc/sys/__sysctl.c minix/lib/libc/sys/mount.c minix/lib/libc/sys/loadname.c; do
        case "$source" in
            minix/lib/libsys/*) set -- -D_SYSTEM; symbol=_kernel_call;;
            */loadname.c) set --; symbol=strlen;;
            *) set --; symbol=_syscall;;
        esac
        object="$work/${source##*/}.$bits.o"
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 "$@" \
            -nostdinc -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
            -std=gnu99 -Wformat -Werror -Iminix -Iminix/lib/libsys -Ilib/libc/include \
            -c "$source" -o "$object"
        "${READELF:-readelf}" -h "$object" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        "${NM:-nm}" -u "$object" > "$work/imports"
        awk -v sym="$symbol" '$NF==sym && $(NF-1)=="U"{yes=1} END{exit !yes}' "$work/imports"
        count=$((count+1))
    done
    test "$count" -eq 11
    echo "PASS: $label ELF$bits eleven actual MINIX IPC consumer objects with real provider imports; no target execution"
done
