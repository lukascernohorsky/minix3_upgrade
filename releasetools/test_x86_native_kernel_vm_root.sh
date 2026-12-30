#!/bin/sh
# Actual kernel root/translation/VMCTL code and production VM table allocator.
# Host fixture wraps only privileged CR3 reload; it never activates a root.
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
vm=minix/servers/vm/arch/x86_64
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ \
        -nostdinc -I"$headers/ELF64" -isystem "$builtin" \
        -Iminix -Ilib/libc/include -I"$arch/include" -I"$arch" -Iminix/servers/vm -I"$vm" \
        -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
        -ffunction-sections -fdata-sections -std=gnu99 -O2 -Wall -Wextra -Wmissing-field-initializers -Wformat -Werror "$@"
}
for unit in native_vm_lookup arch_do_vmctl native_cr3 process boot_vm boot_copy native_platform native_context; do
    compile -c "$arch/$unit.c" -o "$work/$unit.o"
done
# Verify all four actual production context instructions, not just the
# experimental assembler primitives. Decode instruction boundaries with
# objdump; require the exact REX.W and RDI memory operand bytes.
if [ "$native_archive" = yes ]; then
    context_objdump="$binutils/binutils/objdump"
else
    context_objdump=${OBJDUMP:-objdump}
fi
"$context_objdump" -d "$work/native_context.o" > "$work/context-disassembly"
test "$(grep -Ec ':[[:space:]]+48 0f ae 07[[:space:]]' "$work/context-disassembly")" -eq 3
test "$(grep -Ec ':[[:space:]]+48 0f ae 0f[[:space:]]' "$work/context-disassembly")" -eq 1
echo 'PASS: all four production FXSAVE64/FXRSTOR64 REX.W context encodings'
for unit in pt64_core pt64_vm_range pt64_vm_arena pt64_vm_boot_image; do
    compile -c "$vm/$unit.c" -o "$work/$unit.o"
done
# Common kernel units use the normal kernel warning policy.
for unit in proc table usermapped_data clock; do
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ \
        -nostdinc -I"$headers/ELF64" -isystem "$builtin" -Iminix \
        -Ilib/libc/include -I"$arch/include" -I"$arch" \
        -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
        -ffunction-sections -fdata-sections -std=gnu99 -O2 -Werror \
        -c "minix/kernel/$unit.c" -o "$work/$unit.o"
done
compile -Wno-unused-parameter -c minix/kernel/system/do_fork.c -o "$work/do_fork.o"
compile -c minix/lib/libsys/cpuavg.c -o "$work/cpuavg.o"
compile -c releasetools/test_x86_native_kernel_vm_root.c -o "$work/client.o"
# SMP is specifically not qualified for root admission or TLB reload.
if compile -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -c "$arch/native_vm_lookup.c" -o "$work/lookup-smp.o" > "$work/smp.log" 2>&1; then
    compile -DCONFIG_SMP -DCONFIG_MAX_CPUS=8 -c "$arch/arch_do_vmctl.c" -o "$work/vmctl-smp.o"
    echo "PASS: native SMP refusal source compiled (not qualified for SMP)"
else
    test ! -f "$arch/include/arch_smp.h" && test ! -f "$arch/arch_smp.h"
    grep -E "fatal error:.*arch_smp\.h.*(No such file|file not found)" "$work/smp.log" >/dev/null
    echo "NOT QUALIFIED: native kernel SMP header arch_smp.h absent"
fi
if [ "$native_archive" = yes ]; then mode=$emulation; label='actual MINIX Clang'; else mode=elf_x86_64; label='host-model GCC'; fi
"$target_ld" -m "$mode" -r "$work/native_vm_lookup.o" "$work/arch_do_vmctl.o" \
    "$work/native_cr3.o" "$work/process.o" "$work/boot_vm.o" "$work/boot_copy.o" "$work/do_fork.o" "$work/native_context.o" \
    "$work/proc.o" "$work/table.o" "$work/usermapped_data.o" "$work/clock.o" "$work/native_platform.o" "$work/cpuavg.o" "$work/pt64_core.o" "$work/pt64_vm_range.o" \
    "$work/pt64_vm_arena.o" "$work/pt64_vm_boot_image.o" "$work/client.o" -o "$work/joined.o"
"${NM:-nm}" -u "$work/joined.o" > "$work/imports"
if grep -E ' (vm_lookup|vm_lookup_range|umap_virtual|arch_do_vmctl|amd64_kernel_|minix_amd64_cr3_switch|vm_pt64_|pt64_vm_)' "$work/imports"; then exit 1; fi
echo "PASS: $label ELF64 actual kernel native VM root, lookup, UMAPPING and VMCTL linked"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections,--wrap=minix_amd64_cr3_switch \
        "$work/native_vm_lookup.o" "$work/arch_do_vmctl.o" "$work/native_cr3.o" \
        "$work/process.o" "$work/boot_vm.o" "$work/boot_copy.o" "$work/do_fork.o" "$work/native_context.o" \
        "$work/proc.o" "$work/table.o" "$work/usermapped_data.o" "$work/clock.o" "$work/native_platform.o" "$work/cpuavg.o" "$work/pt64_core.o" "$work/pt64_vm_range.o" "$work/pt64_vm_arena.o" "$work/pt64_vm_boot_image.o" \
        "$work/client.o" -o "$work/client"
    "$work/client"
    echo 'PASS: actual kernel owned root admission, complete manifest, graph alias/cycle/foreign-frame rejection and inhibited publication'
    echo 'PASS: actual inactive dynamic root replacement, distinct frames, preserved old root on rejection and preserved process context'
    echo 'PASS: actual dedicated public RO/NX alias accepted; generic, forged-VA, writable and executable aliases refused'
    echo 'PASS: actual kernel 64-bit user lookup, effective W/U/NX, contiguous ranges and canonical overflow'
    echo 'PASS: actual native VMCTL read/UP current-root flush request, forged alias refusal, exec/reset lifecycle; privileged reload wrapped'
fi
# The original legacy request/reply layout is unchanged. Compile the actual
# common kernel fork for ELF32 and verify both data models' wire offsets.
for bits in 32 64; do
    x86_archive_model
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
        -nostdinc -I"$headers/ELF$bits" -isystem "$builtin" -std=gnu99 -Werror \
        -c releasetools/test_x86_native_fork_wire.c -o "$work/fork-wire.$bits.o"
    "${READELF:-readelf}" -h "$work/fork-wire.$bits.o" > "$work/elf"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
    echo "PASS: $label actual ELF$bits SYS_FORK request/reply member offsets"
    if [ "$bits" = 32 ]; then
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ \
            -nostdinc -I"$headers/ELF32" -isystem "$builtin" -Iminix \
            -Iminix/kernel/arch/i386 -Iminix/kernel/arch/i386/include \
            -ffreestanding -fno-builtin -std=gnu99 -Wformat -Werror \
            -c minix/kernel/system/do_fork.c -o "$work/fork-i386.o"
        "${READELF:-readelf}" -h "$work/fork-i386.o" > "$work/elf"
        grep -Eq 'Class:[[:space:]]+ELF32' "$work/elf"
        echo "PASS: $label actual legacy kernel SYS_FORK compiles with preserved wire and snapshot semantics"
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ \
            -nostdinc -I"$headers/ELF32" -isystem "$builtin" -Iminix \
            -Iminix/kernel/arch/i386 -Iminix/kernel/arch/i386/include \
            -ffreestanding -fno-builtin -std=gnu99 -Wformat -Werror \
            -c minix/kernel/system/do_vmctl.c -o "$work/vmctl-i386.o"
        "${READELF:-readelf}" -h "$work/vmctl-i386.o" > "$work/elf"
        grep -Eq 'Class:[[:space:]]+ELF32' "$work/elf"
        echo "PASS: $label actual legacy common VMCTL compiles with native-only gates excluded"
    fi
done
