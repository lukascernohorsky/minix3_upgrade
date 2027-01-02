#!/bin/sh
# Compile all actual random driver objects via the production makefile in
# both address widths. No service admission, device I/O or entropy.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE STAGED_HEADERS" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
x86_archive_check_input "$headers"
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; active_cc=clang; else label='host-model GCC'; active_cc=gcc; fi
directory="$root/minix/drivers/system/random"
for bits in 32 64; do
    case "$bits" in 32) machine=i386; arch=i386; desc='Intel 80386';; 64) machine=amd64; arch=x86_64; desc='Advanced Micro Devices X86-64';; esac
    x86_archive_model
    inc="$headers/ELF$bits"
    grep -Fxq "#define MINIX_IPC_CONFIG_PAYLOAD_BYTES $MINIX_IPC_PAYLOAD" "$inc/minix/ipc_abi_config.h"
    obj="$work/$bits"; mkdir "$obj"
    build()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-nostdinc -I$inc -isystem $builtin -I$root/minix -I$directory -I$directory/aes -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_FORTIFY_SOURCE=2" \
            CFLAGS="-fno-builtin -fno-common -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -Wformat=2 -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$directory" MACHINE="$machine" MACHINE_ARCH="$arch" \
            NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$obj" MAKECONF=/dev/null USETOOLS=no MKUNPRIVED=yes \
            MINIX_IPC_PAYLOAD="$MINIX_IPC_PAYLOAD" CC="$model_cc $model_flags" ACTIVE_CC="$active_cc" "$@"
    }
    test "$(build -V '${PROG}')" = random
    test "$(build -V '${SRCS}')" = 'main.c random.c virtio_entropy.c rijndael_api.c rijndael_alg.c'
    test "$(build -V '${LDADD}')" = '-nodefaultlibs -lchardriver -lsys -lsys -lminc'
    for unit in main random virtio_entropy rijndael_api rijndael_alg; do
        if ! build "$unit.o" > "$work/compile.log" 2>&1; then cat "$work/compile.log"; exit 1; fi
        "${READELF:-readelf}" -hW "$obj/$unit.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$desc" "$work/elf"
        grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
    done
    printf '%s\n' "PASS: $label production NBMake ELF$bits IPC$MINIX_IPC_PAYLOAD five random driver objects (not executed)"
done
