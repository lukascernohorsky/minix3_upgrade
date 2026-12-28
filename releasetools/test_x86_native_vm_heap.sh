#!/bin/sh
# Exercise the real VM heap controller, not an actual native kernel boot.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
. releasetools/x86-native-archive-tools.sh
x86_archive_mode
test "$native_archive" = no
bits=64; x86_archive_model
vm=minix/servers/vm
compile() {
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM=1 \
        -nostdinc -I"$headers/ELF64" -isystem "$builtin" -Iminix -Ilib/libc/include \
        -I"$vm" -I"$vm/arch/x86_64" -fno-builtin -fno-pie -fno-pic \
        -fno-stack-protector -ffunction-sections -fdata-sections -std=gnu99 -Werror -O2 "$@"
}
compile -c "$vm/arch/x86_64/pagetable.c" -o "$work/pagetable.o"
# The expanded native VM also imports the normal direct-grant wrapper.
# Link the real libsys object; the heap adapter traps unexpected calls.
compile -Iminix/lib/libsys -c minix/lib/libsys/sys_safecopy.c -o "$work/sys_safecopy.o"
compile -c releasetools/test_x86_native_vm_heap.c -o "$work/test.o"
"${CC:-cc}" -m64 -c releasetools/test_x86_native_vm_heap_host.c -o "$work/host.o"
"${CC:-cc}" -m64 -no-pie -Wl,--gc-sections,--defsym,_end=0x10000000 \
    "$work/pagetable.o" "$work/sys_safecopy.o" "$work/test.o" "$work/host.o" -o "$work/test"
"$work/test" || { status=$?; echo "VM heap host test failed at line/status $status" >&2; exit 1; }
echo "PASS: production VM heap controller grows, zeros, shrinks, retries and rolls back (IPC$MINIX_IPC_PAYLOAD, host syscall adapter)"
