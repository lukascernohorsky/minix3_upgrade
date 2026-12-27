#!/bin/sh
# Build the isolated native AMD64 bootstrap ELF, not the MINIX kernel/release.
# Optional --native-tss selects an isolated descriptor activation payload.
set -eu
LC_ALL=C
export LC_ALL
variant=legacy
case "${1:-}" in
    --native-tss) variant=native-tss; shift ;;
    --native-user) variant=native-user; shift ;;
esac
[ "$#" -eq 1 ] && [ -d "$1" ] || {
    echo "usage: $0 [--native-tss|--native-user] existing-output-directory" >&2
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
if [ "$variant" != legacy ]; then
    ln -s "$(pwd)/minix/include/arch/x86_64/include" "$work/machine"
    # GCC fat LTO keeps the initial relocation audit and compacts the actual
    # native constructors into the unchanged one-page ELF limit. No SIMD.
    # This optional fixture requires GCC with its linker plugin (not target Clang).
    extra_flags="-DMINIX_NATIVE_TSS_SMOKE -mgeneral-regs-only -fno-inline-small-functions -finline-functions-called-once -flto -ffat-lto-objects -ffunction-sections -fdata-sections"
    if [ "$variant" = native-user ]; then
        extra_flags="$extra_flags -DMINIX_NATIVE_USER_SMOKE"
        if [ "${MINIX_BOOT_PAIR:-0}" = 1 ]; then
            if [ -n "${MINIX_CORE_SDK:-}" ]; then
                extra_flags="$extra_flags -DMINIX_BOOT_CORE"
            fi
            sh releasetools/amd64_boot_pair/build.sh "$work"
            extra_flags="$extra_flags -DMINIX_BOOT_PAIR -Ireleasetools/amd64_boot_pair"
        fi
    fi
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
if [ "$variant" != legacy ]; then
    compile -c "$arch/experimental/native_cpu_tables.c" -o "$work/native_cpu_tables.o"
    compile -D_DEFAULT_SOURCE -c common/lib/libc/string/memset.c -o "$work/memset.o"
    ${CC:-cc} -m64 -c "$arch/experimental/native_cpu_tables_activate.S" -o "$work/native_activate.o"
    set -- "$work/native_cpu_tables.o" "$work/native_activate.o" "$work/memset.o"
    if [ "$variant" = native-user ]; then
        ${CC:-cc} -m64 -I "$arch/include" -I "$fixture" -c "$fixture/user_entry.S" -o "$work/user_entry.o"
        compile -c "$arch/boot_memory.c" -o "$work/boot_memory.o"
        compile -c "$arch/native_cr3.c" -o "$work/native_cr3.o"
        set -- "$@" "$work/boot_memory.o" "$work/native_cr3.o"
        if [ "${MINIX_BOOT_PAIR:-0}" = 1 ]; then
            if [ -n "${MINIX_CORE_SDK:-}" ]; then
                ${CC:-cc} -m64 -c "$arch/experimental/core_irq.S" -o "$work/irq0.o"
                set -- "$@" "$work/irq0.o"
                for unit in proc table cpulocals clock interrupt arch/x86_64/pc system usermapped_data arch/x86_64/process arch/x86_64/experimental/boot_pair; do
                    obj="$work/kernel-${unit##*/}.o"
                    ${CC:-cc} -m64 -std=gnu99 "$size_opt" -ffreestanding -fno-builtin -fpie \
                        -mno-red-zone -fno-stack-protector -fno-asynchronous-unwind-tables \
                        -Werror -U_FORTIFY_SOURCE -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ \
                        -nostdinc -I"$MINIX_CORE_SDK/ELF64" -isystem "$(cc -print-file-name=include)" \
                        -Iminix -I"$arch" -I"$arch/include" -I"$fixture" $extra_flags \
                        -c "minix/kernel/$unit.c" -o "$obj"
                    set -- "$@" "$obj"
                done
            else
                compile -c "$arch/experimental/boot_pair.c" -o "$work/pair.o"
                set -- "$@" "$work/pair.o"
            fi
            ${CC:-cc} -m64 -I "$work" -c "$arch/experimental/native_user_frame.S" -o "$work/frame.o"
            ${CC:-cc} -m64 -c releasetools/amd64_boot_pair/return.S -o "$work/return.o"
            set -- "$@" "$work/modules.o" "$work/frame.o" "$work/return.o"
        else
            set -- "$@" "$work/user_entry.o"
        fi
    fi
else
    compile -c "$fixture/cpu_tables.c" -o "$work/cpu_tables.o"
    set -- "$work/cpu_tables.o"
fi
${CC:-cc} -m64 -c "$arch/experimental/bootstrap_start.S" -o "$work/bootstrap_start.o"
${CC:-cc} -m64 -I "$arch/include" -c "$fixture/cpu_entry.S" -o "$work/cpu_entry.o"
link_payload()
{
    script=$1; output=$2; shift 2
    if [ "$variant" != legacy ]; then
        ${CC:-cc} -m64 "$size_opt" -flto -mgeneral-regs-only -fpie -no-pie -nostdlib -Wl,--gc-sections,-z,max-page-size=4096,--fatal-warnings,--build-id=none \
            -Wl,-T,"$script" -o "$output" \
            "$work/bootstrap_start.o" "$work/payload.o" "$work/bootstrap_memory.o" "$work/bootstrap_memory_accounting.o" "$work/bootstrap_owned_layout.o" "$work/paging_budget.o" "$work/paging_entry.o" "$work/bootstrap_owned_leaf.o" "$work/bootstrap_cpu_features.o" "$work/private_paging.o" "$@" "$work/cpu_entry.o"
    else
    ${LD:-ld} -m elf_x86_64 -z max-page-size=4096 -nostdlib --fatal-warnings \
        -T "$script" -o "$output" \
        "$work/bootstrap_start.o" "$work/payload.o" "$work/bootstrap_memory.o" "$work/bootstrap_memory_accounting.o" "$work/bootstrap_owned_layout.o" "$work/paging_budget.o" "$work/paging_entry.o" "$work/bootstrap_owned_leaf.o" "$work/bootstrap_cpu_features.o" "$work/private_paging.o" "$@" "$work/cpu_entry.o"
    fi
}
link_script="$arch/experimental/bootstrap.lds"
if [ "$variant" = native-user ]; then
    link_script="$arch/experimental/bootstrap_user.lds"
    if [ "${MINIX_BOOT_PAIR:-0}" = 1 ]; then
        link_script="$arch/experimental/bootstrap_pair.lds"
        if [ -n "${MINIX_CORE_SDK:-}" ]; then
            link_script="$arch/experimental/bootstrap_core.lds"
        fi
    fi
fi
link_payload "$link_script" "$work/payload.elf" "$@"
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
# The loader can relocate the payload anywhere in its valid low-half RAM.
# No final ELF relocations alone do not rule out resolved absolute addresses.
# Link the identical inputs again above 4 GiB and compare actual RX bytes.
# Both link scripts enforce the same one-page/no writable-data limits.
[ "$(grep -cF "    . = 0x1000;" "$link_script")" -eq 1 ]
sed "s/    \. = 0x1000;/    . = 0x100001000;/" "$link_script" > "$work/high-base.lds"
link_payload "$work/high-base.lds" "$work/high-base.elf" "$@"
${READELF:-readelf} -h "$work/high-base.elf" > "$work/high-header.txt"
high_entry=$(awk '/Entry point address:/ {print $NF}' "$work/high-header.txt")
[ -n "$high_entry" ] && [ "$((high_entry-entry))" -eq 4294967296 ]
${READELF:-readelf} -r "$work/high-base.elf" > "$work/high-relocs.txt"
grep -Fq "There are no relocations in this file." "$work/high-relocs.txt"
${NM:-nm} -u "$work/high-base.elf" > "$work/high-undefined.txt"
[ ! -s "$work/high-undefined.txt" ]
${OBJCOPY:-objcopy} -O binary -j .text "$work/payload.elf" "$work/low-text.bin"
${OBJCOPY:-objcopy} -O binary -j .text "$work/high-base.elf" "$work/high-text.bin"
[ -s "$work/low-text.bin" ] && cmp "$work/low-text.bin" "$work/high-text.bin"
echo "PASS: $variant payload identical executable bytes after 4 GiB link-base shift"
# Negative control: an absolute link-time address can have zero remaining
# relocations but is not position independent. Never executed or embedded.
cat > "$work/rebase-negative.S" <<'EOF'
.text
.globl amd64_bootstrap_start
amd64_bootstrap_start:
    .quad amd64_bootstrap_start
.section .note.GNU-stack,"",@progbits
EOF
${CC:-cc} -m64 -c "$work/rebase-negative.S" -o "$work/rebase-negative.o"
for base in low high; do
    if [ "$base" = low ]; then script="$link_script"; else script="$work/high-base.lds"; fi
    ${LD:-ld} -m elf_x86_64 -z max-page-size=4096 -nostdlib --fatal-warnings \
        -T "$script" -o "$work/negative-$base.elf" "$work/rebase-negative.o"
    ${READELF:-readelf} -r "$work/negative-$base.elf" > "$work/negative-$base.relocs"
    grep -Fq "There are no relocations in this file." "$work/negative-$base.relocs"
    ${OBJCOPY:-objcopy} -O binary -j .text "$work/negative-$base.elf" "$work/negative-$base.bin"
    [ "$(wc -c < "$work/negative-$base.bin")" -eq 8 ]
done
if cmp -s "$work/negative-low.bin" "$work/negative-high.bin"; then
    echo "FAIL: absolute-address negative control did not change linked bytes" >&2
    exit 1
fi
echo "PASS: $variant link-base gate detects a resolved absolute address (negative control)"
if [ "$variant" != legacy ]; then
    ${OBJDUMP:-objdump} -d "$work/payload.elf" > "$work/disassembly.txt"
    for insn in lgdt lidt ltr sgdt sidt str iretq; do
        grep -Eq "[[:space:]]$insn([[:space:]]|$)" "$work/disassembly.txt"
    done
    ! grep -Eq "%(xmm|ymm|zmm|mm)[0-9]" "$work/disassembly.txt"
fi
mv "$work/payload.elf" "$out/payload.elf"
echo 'PASS: standalone experimental native AMD64 bootstrap ELF'
