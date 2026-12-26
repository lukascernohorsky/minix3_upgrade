#!/bin/sh
# Actual production bounded mount metadata layout and length encoding.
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
_Static_assert(sizeof(mess_lc_vfs_mount) == 56, "actual mount IPC size");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->flags) == 4, "flag width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->devlen) == 4, "device length width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->pathlen) == 4, "path length width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->typelen) == 4, "type length width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->labellen) == 4, "label length width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->dev) == sizeof(void *), "native address width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->path) == sizeof(void *), "native address width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->type) == sizeof(void *), "native address width");
_Static_assert(sizeof(((mess_lc_vfs_mount *)0)->label) == sizeof(void *), "native address width");
_Static_assert(__builtin_offsetof(mess_lc_vfs_mount, flags) == 0 &&
    __builtin_offsetof(mess_lc_vfs_mount, devlen) == 4 &&
    __builtin_offsetof(mess_lc_vfs_mount, pathlen) == 8 &&
    __builtin_offsetof(mess_lc_vfs_mount, typelen) == 12 &&
    __builtin_offsetof(mess_lc_vfs_mount, labellen) == 16, "historical length locations");
#ifdef __LP64__
_Static_assert(__builtin_offsetof(mess_lc_vfs_mount, dev) == 24 &&
    __builtin_offsetof(mess_lc_vfs_mount, path) == 32 &&
    __builtin_offsetof(mess_lc_vfs_mount, type) == 40 &&
    __builtin_offsetof(mess_lc_vfs_mount, label) == 48, "native addresses");
#else
_Static_assert(__builtin_offsetof(mess_lc_vfs_mount, dev) == 20 &&
    __builtin_offsetof(mess_lc_vfs_mount, path) == 24 &&
    __builtin_offsetof(mess_lc_vfs_mount, type) == 28 &&
    __builtin_offsetof(mess_lc_vfs_mount, label) == 32, "historical addresses");
#endif
int main(void)
{
    size_t i;
    for (i = 0; i <= 65536; i++)
        if (minix_ipc_mount_length(i) != i) return 1;
    if (minix_ipc_mount_length(0) != 0 ||
        minix_ipc_mount_length(UINT32_MAX-1) != UINT32_MAX-1 ||
        minix_ipc_mount_length(UINT32_MAX) != UINT32_MAX) return 2;
#ifdef __LP64__
    if (minix_ipc_mount_length((size_t)UINT32_MAX + 1) != UINT32_MAX ||
        minix_ipc_mount_length((size_t)UINT32_MAX + 2) != UINT32_MAX ||
        minix_ipc_mount_length(SIZE_MAX) != UINT32_MAX) return 3;
#endif
    return 0;
}
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    cmp "$root/minix/include/minix/ipc_mount.h" "$inc/minix/ipc_mount.h"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
        -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin -std=gnu99 \
        -Wall -Wextra -Werror -c "$work/mount.c" -o "$work/mount$bits.o"
    "${READELF:-readelf}" -h "$work/mount$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    echo "PASS: $label ELF$bits actual 56-byte mount payload and checked length encoding; no target execution"
    if [ "$bits" = 32 ]; then
        for source in minix/lib/libc/sys/mount.c minix/servers/vfs/mount.c; do
            x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
                -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -nostdinc -I"$inc" \
                -isystem "$builtin" -ffreestanding -std=gnu99 -Werror -fsyntax-only \
                -Iminix -Iminix/servers/vm -Iminix/servers/vm/arch/i386 -Ilib/libc/include "$source"
        done
        echo "PASS: $label ELF32 actual mount sender and receiver syntax with receiver bound assertion; no target execution"
    fi
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 "$work/mount64.o" -o "$work/host-mount"
    "$work/host-mount"
    echo "PASS: host-ABI ELF64 actual mount length helper preserves 65537 values and rejects overflow by sentinel"
fi
