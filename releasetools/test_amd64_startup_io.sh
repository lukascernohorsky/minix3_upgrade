#!/bin/sh
# Target-header controls and actual shared VFS record locking, with an
# inert host copy boundary. Also compile the changed shared code as i386.
set -eu
[ "$#" -eq 1 ] || exit 2
sdk=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cc=${CC:-cc}
builtin=$("$cc" -print-file-name=include)
vfs=minix/servers/vfs
compile() {
    bits=$1; shift
    case "$bits" in 64) arch=x86_64;; 32) arch=i386;; *) exit 2;; esac
    "$cc" -m"$bits" -D__NetBSD__ -D__minix -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$sdk/ELF$bits" -isystem "$builtin" -Iminix -I"$vfs" \
        -I"minix/kernel/arch/$arch/include" -ffunction-sections -fdata-sections \
        -fno-pie -fno-pic -fno-builtin -std=gnu99 -Werror -O2 "$@"
}
compile 64 -c releasetools/test_amd64_startup_io.c -o "$work/scope.o"
"$cc" -m64 -no-pie "$work/scope.o" -o "$work/scope"
"$work/scope"
compile 64 -c "$vfs/lock.c" -o "$work/lock.o"
compile 64 -c releasetools/test_vfs_record_locks.c -o "$work/lock-test.o"
"$cc" -m64 -no-pie -Wl,--gc-sections "$work/lock.o" "$work/lock-test.o" -o "$work/lock-test"
"$work/lock-test"
compile 32 -c "$vfs/lock.c" -o "$work/lock32.o"
readelf -h "$work/lock32.o" | grep -Eq 'Class:[[:space:]]+ELF32'
echo 'PASS: shared record-lock object also compiles for i386/IPC56'
