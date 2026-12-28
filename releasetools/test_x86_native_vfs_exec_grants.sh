#!/bin/sh
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
x86_archive_mode
test "$native_archive" = no
bits=64; x86_archive_model
vfs=minix/servers/vfs
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM=1         -nostdinc -I"$headers/ELF64" -isystem "$builtin" -Iminix -Ilib/libc/include -I"$vfs"         -fno-builtin -fno-pie -fno-pic -fno-stack-protector -ffunction-sections         -fdata-sections -std=gnu99 -Werror -O2 "$@"
}
compile -c "$vfs/request.c" -o "$work/request.o"
compile -c releasetools/test_x86_native_vfs_exec_grants.c -o "$work/client.o"
"${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/request.o" "$work/client.o" -o "$work/client"
"$work/client"
echo "PASS: actual VFS request wrappers choose directional own-buffer direct grants, retain foreign-buffer magic/TRY and revoke/retry (IPC$MINIX_IPC_PAYLOAD)"
