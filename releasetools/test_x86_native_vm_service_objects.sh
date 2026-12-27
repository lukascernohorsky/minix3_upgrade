#!/bin/sh
# Compile all common production VM objects; the active page-table backend
# and full VM link/launch are deliberately outside this qualification.
set -eu
[ "$#" -eq 1 ] || exit 2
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
vm=minix/servers/vm
units='acl alloc break cache dma_lease dma_lease_vm exit fdref fork main mem_anon mem_anon_contig mem_cache mem_directphys mem_file mem_shared mmap pagefaults pb region regionavl rs slaballoc utility vfs'
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$inc" -isystem "$builtin" -I"$vm" -I"$vm/arch/$arch" -Iminix \
        -fno-builtin -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -Wformat -Werror "$@"
}
for bits in 32 64; do
    case "$bits" in 32) arch=i386; machine='Intel 80386';; 64) arch=x86_64; machine='Advanced Micro Devices X86-64';; esac
    x86_archive_model
    inc="$headers/ELF$bits"
    count=0
    for unit in $units; do
        obj="$work/$unit.$bits.o"
        compile -c "$vm/$unit.c" -o "$obj"
        "${READELF:-readelf}" -h "$obj" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
        grep -F "$machine" "$work/elf" >/dev/null
        count=$((count+1))
    done
    test "$count" = 25
    compile -O2 -Wall -Wextra -Wconversion -Wshadow -Wstrict-prototypes \
        -c releasetools/test_vm_boot_module_source.c -o "$work/source.$bits.o"
    "${READELF:-readelf}" -h "$work/source.$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    grep -F "$machine" "$work/elf" >/dev/null
    echo "PASS: $label ELF$bits actual VM boot module source bounds; compile-only"
    echo "PASS: $label ELF$bits all 25 actual common VM service objects; no full VM link or execution"
done
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/source.64.o" -o "$work/source"
    "$work/source"
    echo 'PASS: actual VM module source bounds, short headers, physical and file overflow host cases'
fi
compile -c releasetools/test_x86_native_vm_boot_memory.c -o "$work/boot.o"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/boot.o" -o "$work/client"
    "$work/client"
    echo 'PASS: native VM boot memory range validator positive and negative host cases'
fi
compile -c releasetools/test_x86_native_boot_modules.c -o "$work/modules.o"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/modules.o" -o "$work/modules"
    "$work/modules"
    echo 'PASS: native kernel and VM module order, page ownership and 4 GiB limit'
fi
