#!/bin/sh
# Actual production path payload, sender representation helper and boundary
# checks. No target execution, external copy, filesystem or service request.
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
cat > "$work/path.c" <<'C'
#include <minix/ipc_path.h>
_Static_assert(sizeof(mess_lc_vfs_path) == EXPECTED_PATH, "actual IPC path payload size");
_Static_assert(sizeof(((mess_lc_vfs_path *)0)->buf) == 40, "full inline path");
_Static_assert(sizeof(((mess_lc_vfs_path *)0)->name) == sizeof(void *), "native address");
_Static_assert(sizeof(((mess_lc_vfs_path *)0)->len) == sizeof(size_t), "native length");
#ifdef __LP64__
_Static_assert(__builtin_offsetof(mess_lc_vfs_path, name) == 0, "native address");
_Static_assert(__builtin_offsetof(mess_lc_vfs_path, len) == 8, "native length");
_Static_assert(__builtin_offsetof(mess_lc_vfs_path, flags) == 16, "native flags");
_Static_assert(__builtin_offsetof(mess_lc_vfs_path, mode) == 20, "native mode");
_Static_assert(__builtin_offsetof(mess_lc_vfs_path, buf) == 24, "native inline storage");
#else
_Static_assert(__builtin_offsetof(mess_lc_vfs_path, name) == 0, "legacy address");
_Static_assert(__builtin_offsetof(mess_lc_vfs_path, len) == 4, "legacy length");
_Static_assert(__builtin_offsetof(mess_lc_vfs_path, flags) == 8, "legacy flags");
_Static_assert(__builtin_offsetof(mess_lc_vfs_path, mode) == 12, "legacy mode");
_Static_assert(__builtin_offsetof(mess_lc_vfs_path, buf) == 16, "legacy inline bytes");
#endif
int main(void)
{
    mess_lc_vfs_path path;
    char short_name[40], long_name[41];
    size_t i;
    for (i = 0; i < sizeof(short_name)-1; i++) short_name[i] = 'a' + i % 23;
    short_name[39] = 0;
    for (i = 0; i < sizeof(long_name)-1; i++) long_name[i] = 'A' + i % 23;
    long_name[40] = 0;
    path.flags = 123;
    path.mode = 0750;
    minix_ipc_path_load(&path, "x", 2);
    if (path.len != 2 || !minix_ipc_path_is_inline(path.len) ||
        path.buf[0] != 'x' || path.buf[1] != 0) return 1;
    minix_ipc_path_load(&path, short_name, sizeof(short_name));
    if (path.len != 40 || !minix_ipc_path_is_inline(path.len)) return 2;
    for (i = 0; i < sizeof(short_name); i++) if (path.buf[i] != short_name[i]) return 3;
    if (path.name != (vir_bytes)short_name) return 4;
    minix_ipc_path_load(&path, long_name, sizeof(long_name));
    if (path.len != 41 || minix_ipc_path_is_inline(path.len) ||
        path.name != (vir_bytes)long_name) return 5;
    if (path.flags != 123 || path.mode != 0750) return 6;
    minix_ipc_path_load(&path, short_name, sizeof(short_name));
    if (!minix_ipc_path_is_inline(path.len)) return 7;
    for (i = 0; i < sizeof(short_name); i++) if (path.buf[i] != short_name[i]) return 8;
    if (path.flags != 123 || path.mode != 0750) return 9;
    return 0;
}
C
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    case "$bits" in 32) expected=56;; 64) expected=64;; esac
    cmp "$root/minix/include/minix/ipc_path.h" "$inc/minix/ipc_path.h"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -DEXPECTED_PATH="$expected" -nostdinc \
        -I"$inc" -isystem "$builtin" -ffreestanding -fno-builtin -std=gnu99 \
        -Wall -Wextra -Werror -c "$work/path.c" -o "$work/path$bits.o"
    "${READELF:-readelf}" -h "$work/path$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    echo "PASS: $label ELF$bits actual $expected-byte pathname payload and full native address/inline storage; no target execution"
    # Actual C sender now compiles with the complete native message header.
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -nostdinc -I"$inc" \
        -isystem "$builtin" -ffreestanding -std=gnu99 -Werror -fsyntax-only \
        -Iminix -Ilib/libc/include minix/lib/libc/sys/loadname.c
    echo "PASS: $label ELF$bits actual pathname sender syntax with full IPC header; no target execution"
    if [ "$bits" = 32 ]; then
        # The real legacy sender and receiver still compile against the
        # unchanged 32-bit message ABI and freshly installed headers.
        for source in minix/servers/vfs/utility.c; do
            x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
                -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -nostdinc -I"$inc" \
                -isystem "$builtin" -ffreestanding -std=gnu99 -Werror -fsyntax-only \
                -Iminix -Iminix/servers/vm -Iminix/servers/vm/arch/i386 -Ilib/libc/include "$source"
        done
        echo "PASS: $label ELF32 actual pathname sender and receiver syntax; no target execution"
    fi
done
if [ "$native_archive" = no ]; then
    # Regular host ABI execution of only the pure representation helper.
    "${CC:-cc}" -m64 "$work/path64.o" -o "$work/host-path"
    "$work/host-path"
    echo "PASS: host-ABI ELF64 actual pathname helper short/40/41 byte and roundtrip boundary checks"
fi
