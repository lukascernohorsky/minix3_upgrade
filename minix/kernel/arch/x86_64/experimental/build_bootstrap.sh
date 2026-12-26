#!/bin/sh
# Build the isolated native AMD64 bootstrap ELF, not the MINIX kernel/release.
# Optional --native-tss selects an isolated descriptor activation payload.
set -eu
LC_ALL=C
export LC_ALL
variant=legacy
if [ "${1:-}" = --native-tss ]; then
    variant=native-tss
    shift
fi
[ "$#" -eq 1 ] && [ -d "$1" ] || {
    echo "usage: $0 [--native-tss] existing-output-directory" >&2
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
extra_flags=
if [ "$variant" = native-tss ]; then
    ln -s "$(pwd)/minix/include/arch/x86_64/include" "$work/machine"
    # GCC fat LTO keeps the initial relocation audit and compacts the actual
    # native constructors into the unchanged one-page ELF limit. No SIMD.
    # This optional fixture requires GCC with its linker plugin (not target Clang).
    extra_flags="-DMINIX_NATIVE_TSS_SMOKE -mgeneral-regs-only -fno-inline-small-functions -finline-functions-called-once -flto -ffat-lto-objects -ffunction-sections -fdata-sections"
fi
compile()
{
    ${CC:-cc} -m64 -std=c11 "$size_opt" -fno-inline-functions-called-once -Wall -Wextra -Werror -ffreestanding \
        -fno-stack-protector -fno-asynchronous-unwind-tables \
        -fno-unwind-tables -fno-builtin -mno-red-zone -fpie -fno-ident \
        -I "$arch/include" -I "$fixture" -I "$work" $extra_flags "$@"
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
if [ "$variant" = native-tss ]; then
    compile -c "$arch/experimental/native_cpu_tables.c" -o "$work/native_cpu_tables.o"
    compile -D_DEFAULT_SOURCE -c common/lib/libc/string/memset.c -o "$work/memset.o"
    ${CC:-cc} -m64 -c "$arch/experimental/native_cpu_tables_activate.S" -o "$work/native_activate.o"
    set -- "$work/native_cpu_tables.o" "$work/native_activate.o" "$work/memset.o"
else
    compile -c "$fixture/cpu_tables.c" -o "$work/cpu_tables.o"
    set -- "$work/cpu_tables.o"
fi
${CC:-cc} -m64 -c "$arch/experimental/bootstrap_start.S" -o "$work/bootstrap_start.o"
${CC:-cc} -m64 -I "$arch/include" -c "$fixture/cpu_entry.S" -o "$work/cpu_entry.o"
if [ "$variant" = native-tss ]; then
    ${CC:-cc} -m64 "$size_opt" -flto -mgeneral-regs-only -fpie -no-pie -nostdlib -Wl,--gc-sections,-z,max-page-size=4096,--fatal-warnings,--build-id=none \
        -Wl,-T,"$arch/experimental/bootstrap.lds" -o "$work/payload.elf" \
        "$work/bootstrap_start.o" "$work/payload.o" "$work/bootstrap_memory.o" "$work/bootstrap_memory_accounting.o" "$work/bootstrap_owned_layout.o" "$work/paging_budget.o" "$work/paging_entry.o" "$work/bootstrap_owned_leaf.o" "$work/bootstrap_cpu_features.o" "$work/private_paging.o" "$@" "$work/cpu_entry.o"
else
${LD:-ld} -m elf_x86_64 -z max-page-size=4096 -nostdlib --fatal-warnings \
    -T "$arch/experimental/bootstrap.lds" -o "$work/payload.elf" \
    "$work/bootstrap_start.o" "$work/payload.o" "$work/bootstrap_memory.o" "$work/bootstrap_memory_accounting.o" "$work/bootstrap_owned_layout.o" "$work/paging_budget.o" "$work/paging_entry.o" "$work/bootstrap_owned_leaf.o" "$work/bootstrap_cpu_features.o" "$work/private_paging.o" "$@" "$work/cpu_entry.o"
fi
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
if [ "$variant" = native-tss ]; then
    ${OBJDUMP:-objdump} -d "$work/payload.elf" > "$work/disassembly.txt"
    for insn in lgdt lidt ltr sgdt sidt str iretq; do
        grep -Eq "[[:space:]]$insn([[:space:]]|$)" "$work/disassembly.txt"
    done
    ! grep -Eq "%(xmm|ymm|zmm|mm)[0-9]" "$work/disassembly.txt"
fi
mv "$work/payload.elf" "$out/payload.elf"
echo 'PASS: standalone experimental native AMD64 bootstrap ELF'
