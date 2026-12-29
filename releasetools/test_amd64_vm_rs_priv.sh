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
vm=minix/servers/vm
sys=minix/lib/libsys
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM=1 \
        -nostdinc -I"$headers/ELF$bits" -isystem "$builtin" -Iminix -Ilib/libc/include \
        -I"$vm" -I"$vm/arch/$MACHINE_ARCH" -I"$sys" \
        -fno-builtin -fno-pie -fno-pic -fno-stack-protector -ffunction-sections \
        -fdata-sections -std=gnu99 -Werror -O2 "$@"
}
for bits in 32 64; do
    x86_archive_model
    case "$bits" in 32) MACHINE_ARCH=i386;; 64) MACHINE_ARCH=x86_64;; esac
    compile -c "$sys/vm_set_priv.c" -o "$work/client$bits.o"
    compile -c "$vm/rs.c" -o "$work/receiver$bits.o"
    for obj in "$work/client$bits.o" "$work/receiver$bits.o"; do
        "${READELF:-readelf}" -h "$obj" | grep -Eq "Class:[[:space:]]+ELF$bits"
    done
done
# No privileged operation is performed: the native IPC transport and
# the receiving ACL operation are inert recorders in the test fixture.
compile -c releasetools/test_amd64_vm_rs_priv.c -o "$work/test.o"
"${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/client64.o" \
    "$work/receiver64.o" "$work/test.o" -o "$work/test"
"$work/test"
echo "PASS: actual i386 and AMD64 RS/VM objects compile (IPC$MINIX_IPC_PAYLOAD)"
