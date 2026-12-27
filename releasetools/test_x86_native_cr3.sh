#!/bin/sh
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
bits=64
x86_archive_model
arch=minix/kernel/arch/x86_64
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$headers/ELF64" -isystem "$builtin" \
        -I"$arch/include" -ffreestanding -fno-builtin \
        -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -O2 -Werror \
        -Wformat -Wconversion -Wshadow -Wstrict-prototypes -Wmissing-prototypes "$@"
}
compile -c "$arch/native_cr3.c" -o "$work/cr3.o"
compile -c releasetools/test_x86_native_cr3.c -o "$work/client.o"
"${READELF:-readelf}" -h "$work/cr3.o" > "$work/elf"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
grep -Fq 'Advanced Micro Devices X86-64' "$work/elf"
grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
if [ "$native_archive" = yes ]; then mode=$emulation; label='actual MINIX Clang'; else mode=elf_x86_64; label='host-model GCC'; fi
"$target_ld" -m "$mode" -r "$work/cr3.o" "$work/client.o" -o "$work/joined.o"
"${NM:-nm}" -u "$work/joined.o" > "$work/imports"
test ! -s "$work/imports"
"${OBJDUMP:-objdump}" -d "$work/cr3.o" > "$work/disassembly"
grep -E 'mov.*%cr3' "$work/disassembly" >/dev/null
grep -F 'rdmsr' "$work/disassembly" >/dev/null
echo "PASS: $label ELF64 actual kernel native CR3 selection object and closed client"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/joined.o" -o "$work/client"
    "$work/client"
    echo 'PASS: actual native CR3 check validates width, owned arena, CPU mode and expected root without privileged host execution'
fi
