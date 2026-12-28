#!/bin/sh
# Actual kernel arch_boot_proc, real boot memory reservation and reused
# native ELF64 loader; only privileged CR3 reload is wrapped on host.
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
        -Iminix -I"$arch/include" -I"$arch" -Iminix/servers/vm -I"$vm" -Ilib/libc/include \
        -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
        -ffunction-sections -fdata-sections -std=gnu99 -O2 -Wformat -Werror "$@"
}
for unit in native_vm_lookup native_cr3 process boot_vm boot_stack boot_memory boot_memory_publish native_pre_entry; do
    compile -Wall -Wextra -Wmissing-field-initializers -c "$arch/$unit.c" -o "$work/$unit.o"
done
for unit in pt64_core pt64_vm_range pt64_vm_arena pt64_vm_boot_image; do
    compile -Wall -Wextra -Wmissing-field-initializers -c "$vm/$unit.c" -o "$work/$unit.o"
done
compile -c minix/kernel/usermapped_data.c -o "$work/usermapped_data.o"
compile -c minix/lib/libexec/exec_elf.c -o "$work/exec_elf.o"
compile -Wall -Wextra -Wmissing-field-initializers -c releasetools/test_x86_initial_vm_boot.c -o "$work/client.o"
compile -c "$arch/native_entry.S" -o "$work/native_entry.o"
if [ "$native_archive" = yes ]; then mode=$emulation; label='actual MINIX Clang'; else mode=elf_x86_64; label='host-model GCC'; fi
"$target_ld" -m "$mode" -r "$work"/*.o -o "$work/joined.o"
"${NM:-nm}" -u "$work/joined.o" > "$work/imports"
if grep -E ' (amd64_kernel_|arch_boot_proc|arch_proc_init|vm_lookup|vm_pt64_|pt64_vm_|libexec_native_|minix_stack_|minix_get_user_sp|minix_amd64_cr3_switch)' "$work/imports"; then exit 1; fi
echo "PASS: $label ELF64 actual kernel arch_boot_proc linked to physical reservation, native ELF64 loader and shared stack"
# Native entry resolves the real pre-entry symbol; kmain is supplied by the actual kernel graph test.
"${NM:-nm}" -u "$work/native_entry.o" > "$work/entry-imports"
grep -Eq "[[:space:]]U[[:space:]]+__k_unpaged_kmain$" "$work/entry-imports"
compile -Wall -Wextra -Wmissing-field-initializers -c releasetools/test_x86_native_pre_entry.c -o "$work/pre_entry_client.o"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections,--wrap=minix_amd64_cr3_switch -Wl,-T,"$root/releasetools/x86_host_public_page.lds" "$work/usermapped_data.o" "$work/boot_vm.o" \
        "$work/boot_stack.o" "$work/native_vm_lookup.o" "$work/native_cr3.o" "$work/process.o" \
        "$work/pt64_core.o" "$work/pt64_vm_range.o" "$work/pt64_vm_arena.o" \
        "$work/pt64_vm_boot_image.o" "$work/exec_elf.o" "$work/client.o" -o "$work/client"
    "$work/client"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections,--wrap=minix_amd64_cr3_switch -Wl,-T,"$root/releasetools/x86_host_public_page.lds" "$work/usermapped_data.o" "$work/boot_vm.o" \
        "$work/boot_stack.o" "$work/native_vm_lookup.o" "$work/native_cr3.o" "$work/process.o" \
        "$work/pt64_core.o" "$work/pt64_vm_range.o" "$work/pt64_vm_arena.o" \
        "$work/pt64_vm_boot_image.o" "$work/exec_elf.o" "$work/native_pre_entry.o" \
        "$work/boot_memory.o" "$work/boot_memory_publish.o" "$work/pre_entry_client.o" -o "$work/pre_entry_client"
    "$work/pre_entry_client"
    echo "PASS: actual trusted pre-entry normalization, guarded boot parameter handoff, first VM construction and one-shot entry"
    echo 'PASS: actual normalized memory carve, duplicate alias and protected pages refusal, supervisor permission proof, current-root precheck and failed retirement quarantine'
    echo 'PASS: actual first VM ELF64 boot module, root/PC/SP/startup frame, unique payload alias retirement, inhibited publication'
    echo 'PASS: actual inactive kernel-owned user leaf manifest, ordered payloads and bounded capacity'
    echo 'PASS: actual live public kerninfo page, only user RO/NX alias, checked pointer publication and live clock field'
fi
