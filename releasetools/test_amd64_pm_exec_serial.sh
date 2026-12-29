#!/bin/sh
set -eu
[ "$#" = 1 ] || exit 2
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' 0
x86_archive_mode
test "$native_archive" = no
bits=64; x86_archive_model
pm=minix/servers/pm
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM=1 \
        -nostdinc -I"$headers/ELF64" -isystem "$builtin" -Iminix -Ilib/libc/include -I"$pm" \
        -fno-builtin -fno-pie -fno-pic -fno-stack-protector -ffunction-sections \
        -fdata-sections -std=gnu99 -Werror -O2 "$@"
}
compile -c "$pm/exec.c" -o "$work/exec.o"
compile -c "$pm/main.c" -o "$work/main.o"
compile -c "$pm/forkexit.c" -o "$work/forkexit.o"
compile -c releasetools/test_amd64_pm_exec_serial.c -o "$work/model.o"
"${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/exec.o" "$work/model.o" -o "$work/model"
"$work/model"
compile -c releasetools/test_amd64_pm_wait.c -o "$work/wait-model.o"
"${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/forkexit.o" "$work/wait-model.o" -o "$work/wait-model"
"$work/wait-model"
echo "PASS: actual PM native exec/exit serialization, unchanged request arguments (IPC$MINIX_IPC_PAYLOAD)"
