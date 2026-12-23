#!/bin/sh
# Build the isolated native AMD64 bootstrap ELF, not the MINIX kernel/release.
# The one argument is an existing output directory; no input image is accepted.
set -eu
LC_ALL=C
export LC_ALL
[ "$#" -eq 1 ] && [ -d "$1" ] || {
    echo "usage: $0 existing-output-directory" >&2
    exit 2
}
out=$(cd "$1" && pwd -P)
[ ! -e "$out/payload.elf" ] && [ ! -L "$out/payload.elf" ] || {
    echo "payload.elf already exists; choose an empty output directory" >&2
    exit 2
}
cd "$(dirname "$0")/../../../../.."
arch=minix/kernel/arch/x86_64
fixture=releasetools/amd64_boot_smoke
work=$(mktemp -d "$out/.amd64-bootstrap.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
# Prefer the supported size-oriented optimization without changing the layout gate.
size_opt=-Os
if ${CC:-cc} -m64 -std=c11 -Werror -Oz -fsyntax-only -x c /dev/null >/dev/null 2>&1; then
    size_opt=-Oz
fi
compile()
{
    ${CC:-cc} -m64 -std=c11 "$size_opt" -fno-inline-functions-called-once -Wall -Wextra -Werror -ffreestanding \
        -fno-stack-protector -fno-asynchronous-unwind-tables \
        -fno-unwind-tables -fno-builtin -mno-red-zone -fpie -fno-ident \
        -I "$arch/include" -I "$fixture" "$@"
}
compile -c "$arch/experimental/bootstrap_entry.c" -o "$work/payload.o"
compile -c "$arch/experimental/bootstrap_memory.c" -o "$work/bootstrap_memory.o"
compile -c "$arch/experimental/bootstrap_memory_accounting.c" -o "$work/bootstrap_memory_accounting.o"
compile -c "$arch/experimental/bootstrap_owned_layout.c" -o "$work/bootstrap_owned_layout.o"
compile -c "$arch/experimental/paging_budget.c" -o "$work/paging_budget.o"
compile -c "$arch/experimental/paging_entry.c" -o "$work/paging_entry.o"
compile -c "$arch/experimental/bootstrap_owned_leaf.c" -o "$work/bootstrap_owned_leaf.o"
compile -c "$arch/experimental/bootstrap_cpu_features.c" -o "$work/bootstrap_cpu_features.o"
${READELF:-readelf} -rW "$work/payload.o" > "$work/relocs.txt"
grep -Eq 'R_X86_64_PC32[[:space:]]+.*smoke_local_interrupt' "$work/relocs.txt"
! grep -E 'smoke_local_interrupt' "$work/relocs.txt" | grep -Eq 'GOTPCREL|R_X86_64_32|R_X86_64_64'
compile -c "$fixture/private_paging.c" -o "$work/private_paging.o"
compile -c "$fixture/cpu_tables.c" -o "$work/cpu_tables.o"
${CC:-cc} -m64 -c "$arch/experimental/bootstrap_start.S" -o "$work/bootstrap_start.o"
${CC:-cc} -m64 -I "$arch/include" -c "$fixture/cpu_entry.S" -o "$work/cpu_entry.o"
${LD:-ld} -m elf_x86_64 -z max-page-size=4096 -nostdlib --fatal-warnings \
    -T "$arch/experimental/bootstrap.lds" -o "$work/payload.elf" \
    "$work/bootstrap_start.o" "$work/payload.o" "$work/bootstrap_memory.o" "$work/bootstrap_memory_accounting.o" "$work/bootstrap_owned_layout.o" "$work/paging_budget.o" "$work/paging_entry.o" "$work/bootstrap_owned_leaf.o" "$work/bootstrap_cpu_features.o" "$work/private_paging.o" "$work/cpu_tables.o" "$work/cpu_entry.o"
${READELF:-readelf} -h "$work/payload.elf" > "$work/header.txt"
grep -Eq 'Class:[[:space:]]+ELF64' "$work/header.txt"
grep -Eq 'Machine:[[:space:]]+Advanced Micro Devices X86-64' "$work/header.txt"
grep -Eq 'Type:[[:space:]]+EXEC' "$work/header.txt"
entry=$(awk '/Entry point address:/ {print $NF}' "$work/header.txt")
start=$(${NM:-nm} "$work/payload.elf" | awk '$3 == "amd64_bootstrap_start" {print "0x" $1}')
[ -n "$entry" ] && [ -n "$start" ] && [ "$((entry))" -eq "$((start))" ]
${READELF:-readelf} -lW "$work/payload.elf" > "$work/load.txt"
[ "$(grep -c '^[[:space:]]*LOAD[[:space:]]' "$work/load.txt")" -eq 1 ]
! grep -Eq 'INTERP|DYNAMIC' "$work/load.txt"
${READELF:-readelf} -r "$work/payload.elf" > "$work/final-relocs.txt"
grep -Fq 'There are no relocations in this file.' "$work/final-relocs.txt"
${NM:-nm} -u "$work/payload.elf" > "$work/undefined.txt"
[ ! -s "$work/undefined.txt" ]
mv "$work/payload.elf" "$out/payload.elf"
echo 'PASS: standalone experimental native AMD64 bootstrap ELF'
