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
        -I"$arch/include" -Iminix/servers/vm -ffreestanding -fno-builtin \
        -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -O2 -Werror \
        -Wformat -Wconversion -Wshadow -Wstrict-prototypes -Wmissing-prototypes "$@"
}
for unit in boot_memory boot_memory_publish; do
    compile -c "$arch/$unit.c" -o "$work/$unit.o"
    "${READELF:-readelf}" -h "$work/$unit.o" > "$work/elf"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/elf"
    grep -F 'Advanced Micro Devices X86-64' "$work/elf" >/dev/null
    grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
done
compile -c releasetools/test_x86_native_boot_memory.c -o "$work/client.o"
if [ "$native_archive" = yes ]; then mode=$emulation; label='actual MINIX Clang'; else mode=elf_x86_64; label='host-model GCC'; fi
"$target_ld" -m "$mode" -r "$work/boot_memory.o" "$work/boot_memory_publish.o" "$work/client.o" -o "$work/joined.o"
"${NM:-nm}" -u "$work/joined.o" > "$work/imports"
# Compiler may generate only these ordinary C memory primitives.
awk 'NF && $NF !~ /^(memcpy|memset|memmove)$/ { exit 1 }' "$work/imports"
echo "PASS: $label ELF64 actual kernel boot memory planner and kinfo publication objects"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/joined.o" -o "$work/client"
    "$work/client"
    echo 'PASS: actual producer and VM consumer agree; reservations, 4 GiB boundary, capacity, malformed input, atomic publication'
fi
