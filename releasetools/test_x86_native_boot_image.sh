#!/bin/sh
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
x86_archive_check_input "$headers"
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; else label='host-model GCC'; fi
bits=64
x86_archive_model
path=minix/servers/vm/arch/x86_64
inc="$headers/ELF64"
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -Iminix/servers/vm -I"$path" \
        -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
        -std=gnu99 -O2 -Wall -Wextra -Wmissing-field-initializers -Werror -Wformat -Wconversion -Wshadow \
        -Wstrict-prototypes -Wmissing-prototypes "$@"
}
for src in pt64_core pt64_vm_range pt64_vm_boot_image pt64_vm_arena; do
    compile -c "$path/$src.c" -o "$work/$src.o"
done
x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
    -nostdinc -I"$inc" -isystem "$builtin" -Iminix -Ilib/libc/include \
    -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
    -std=gnu99 -O2 -Werror -Wformat -c minix/lib/libexec/exec_elf.c -o "$work/exec_elf.o"
x86_archive_compile -D__NetBSD__ -D_MINIX -nostdinc -I"$inc" -isystem "$builtin" -Ilib/libc/include \
    -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
    -std=gnu99 -O2 -Werror -Wformat -c minix/lib/libc/sys/stack_utils.c -o "$work/stack_utils.o"
compile -c releasetools/test_x86_native_boot_image.c -o "$work/client.o"
"${READELF:-readelf}" -h "$work/pt64_vm_boot_image.o" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
grep -F 'Advanced Micro Devices X86-64' "$work/elf" >/dev/null
"${NM:-nm}" -g --defined-only "$work/pt64_vm_boot_image.o" > "$work/symbols"
awk '{print $NF}' "$work/symbols" > "$work/names"
printf '%s\n' pt64_vm_load_boot_image pt64_vm_load_boot_module pt64_vm_load_boot_module_heap pt64_vm_load_boot_service pt64_vm_load_exec_image pt64_vm_load_exec_image_heap > "$work/expected"
cmp "$work/expected" "$work/names"
if [ "$native_archive" = yes ]; then emu=$emulation; else emu=elf_x86_64; fi
"$target_ld" -m "$emu" -r "$work/pt64_vm_boot_image.o" "$work/pt64_core.o" \
    "$work/pt64_vm_range.o" "$work/pt64_vm_arena.o" "$work/exec_elf.o" "$work/stack_utils.o" "$work/client.o" -o "$work/joined.o"
"${NM:-nm}" -u "$work/joined.o" > "$work/imports"
if grep -E ' (pt64_vm_|vm_pt64_|libexec_native_|minix_stack_)' "$work/imports"; then exit 1; fi
echo "PASS: $label ELF64 actual native boot-image allocator/loader and VM core linked; no target execution"
echo "PASS: $label ELF64 actual native boot-service and shared stack ABI linked; no target execution"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/joined.o" -o "$work/client"
    "$work/client"
    echo 'PASS: actual host-ABI native eager boot image, independent RX/RO/RW/NX payload and zero stack, rollback and sealed lifecycle'
    echo "PASS: actual static exec frame rebuild, malformed inputs and allocation rollback"
    echo "PASS: shared native frame validation and bounded inert interpreter argv/env round-trip"
    echo "PASS: actual 128 KiB exec stack, untouched copied frame, unmapped guard and rollback"
    echo "PASS: actual bounded 512 KiB ordinary exec heap, every page zeroed RW/NX, guard and rollback"
    echo "PASS: actual host-ABI service stack across two pages, argc/argv/envp, ps_strings, explicit top and failure rollback"
    echo 'PASS: actual native boot module physical source above 4 GiB, bounded header, rollback and argv0 startup'
    echo 'PASS: actual boot module through owned root arena, payload detach and empty-root release'
    echo 'PASS: actual boot module private zeroed RW/NX heap reservation and failed allocation rollback'
fi
