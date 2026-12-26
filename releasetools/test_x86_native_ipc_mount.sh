#!/bin/sh
# Actual production mount payload with full native lengths and addresses.
# No target execution, mount, privilege changes or data transfer.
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
cat > "$work/mount.c" <<'C'
#include <minix/ipc_mount.h>
_Static_assert(sizeof(mess_lc_vfs_mount) == EXPECTED_MOUNT, "actual mount IPC size");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->flags) == 4, "flag width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->devlen) == sizeof(size_t), "device length width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->pathlen) == sizeof(size_t), "path length width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->typelen) == sizeof(size_t), "type length width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->labellen) == sizeof(size_t), "label length width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->dev) == sizeof(void *), "native address width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->path) == sizeof(void *), "native address width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->type) == sizeof(void *), "native address width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->label) == sizeof(void *), "native address width");
#ifdef __LP64__
_Static_assert(__builtin_offsetof(mess_lc_vfs_mount, devlen) == 8 &&
    __builtin_offsetof(mess_lc_vfs_mount, pathlen) == 16 &&
    __builtin_offsetof(mess_lc_vfs_mount, typelen) == 24 &&
    __builtin_offsetof(mess_lc_vfs_mount, labellen) == 32, "native lengths");
_Static_assert(__builtin_offsetof(mess_lc_vfs_mount, dev) == 40 &&
    __builtin_offsetof(mess_lc_vfs_mount, path) == 48 &&
    __builtin_offsetof(mess_lc_vfs_mount, type) == 56 &&
    __builtin_offsetof(mess_lc_vfs_mount, label) == 64, "native addresses");
#else
_Static_assert(__builtin_offsetof(mess_lc_vfs_mount, flags) == 0 &&
    __builtin_offsetof(mess_lc_vfs_mount, devlen) == 4 &&
    __builtin_offsetof(mess_lc_vfs_mount, pathlen) == 8 &&
    __builtin_offsetof(mess_lc_vfs_mount, typelen) == 12 &&
    __builtin_offsetof(mess_lc_vfs_mount, labellen) == 16, "historical length locations");
_Static_assert(__builtin_offsetof(mess_lc_vfs_mount, dev) == 20 &&
    __builtin_offsetof(mess_lc_vfs_mount, path) == 24 &&
    __builtin_offsetof(mess_lc_vfs_mount, type) == 28 &&
    __builtin_offsetof(mess_lc_vfs_mount, label) == 32, "historical addresses");
#endif
mess_lc_vfs_mount native_mount;
int main(void)
{
    mess_lc_vfs_mount a = {.flags = 0}, b;
    a.flags = 87;
    a.devlen = SIZE_MAX;
    a.pathlen = SIZE_MAX-1;
    a.typelen = 0;
    a.labellen = 16;
    b = a;
    if (b.flags != 87 || b.devlen != SIZE_MAX || b.pathlen != SIZE_MAX-1 ||
        b.typelen != 0 || b.labellen != 16) return 1;
    return 0;
}
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    case "$bits" in 32) expected=56;; 64) expected=96;; esac
    cmp "$root/minix/include/minix/ipc_mount.h" "$inc/minix/ipc_mount.h"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DEXPECTED_MOUNT="$expected" -nostdinc \
        -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin -std=gnu99 \
        -Wall -Wextra -Werror -c "$work/mount.c" -o "$work/mount$bits.o"
    "${READELF:-readelf}" -h "$work/mount$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    echo "PASS: $label ELF$bits actual $expected-byte mount payload and full native widths; no target execution"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -nostdinc -I"$inc" \
        -isystem "$builtin" -ffreestanding -std=gnu99 -Werror -fsyntax-only \
        -Iminix -Ilib/libc/include minix/lib/libc/sys/mount.c
    echo "PASS: $label ELF$bits actual mount sender syntax with full IPC header; no target execution"
    if [ "$bits" = 32 ]; then
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
            -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -nostdinc -I"$inc" \
            -isystem "$builtin" -ffreestanding -std=gnu99 -Werror -fsyntax-only \
            -Iminix -Iminix/servers/vm -Iminix/servers/vm/arch/i386 -Ilib/libc/include minix/servers/vfs/mount.c
        echo "PASS: $label ELF32 actual mount receiver syntax; no target execution"
    fi
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/mount64.o" -o "$work/host-mount"
    "$work/host-mount"
    echo "PASS: host-ABI ELF64 actual mount representation retains full native length values"
fi
