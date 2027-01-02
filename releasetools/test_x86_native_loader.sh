#!/bin/sh
# Actual native kernel linker layout and EFI handoff producer, using real
# staged headers. Host-only runtime tests never activate privileged state.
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
        -Iminix -I"$arch/include" -I"$arch" -I"$arch/bootloader" -Iminix/servers/vm -I"$vm" -Ilib/libc/include \
        -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
        -ffunction-sections -fdata-sections -std=gnu99 -O2 -Wformat -Werror "$@"
}
if [ "$native_archive" = yes ]; then mode=$emulation; label='actual MINIX Clang'; else mode=elf_x86_64; label='host-model GCC'; fi
compile -c releasetools/amd64_native_loader_layout.S -o "$work/layout.o"
"$target_ld" -m "$mode" -z max-page-size=0x1000 -z common-page-size=0x1000 --fatal-warnings -T "$arch/kernel.lds" -o "$work/kernel-layout.elf" "$work/layout.o"
"${READELF:-readelf}" -lW "$work/kernel-layout.elf" > "$work/layout"
test "$(grep -c '^  LOAD ' "$work/layout")" -eq 3
# Compile true producer and CPU transfer; independently retain known unresolved libc providers.
compile -Wall -Wextra -Wmissing-field-initializers -c "$arch/bootloader/native_loader.c" -o "$work/native_loader.o"
compile -Wall -Wextra -Wmissing-field-initializers -c "$arch/bootloader/native_bios_map.c" -o "$work/native_bios_map.o"
compile -Wall -Wextra -Wmissing-field-initializers -c "$arch/bootloader/native_efi_finish.c" -fshort-wchar -DGNU_EFI_USE_MS_ABI -I sys/external/bsd/gnu-efi/dist/inc -o "$work/native_efi_finish.o"
compile -c "$arch/bootloader/native_transfer.S" -o "$work/native_transfer.o"
for unit in native_vm_lookup native_cr3 process boot_vm boot_stack boot_memory boot_memory_publish native_pre_entry; do
    compile -Wall -Wextra -Wmissing-field-initializers -c "$arch/$unit.c" -o "$work/$unit.o"
done
compile -Wall -Wextra -Wmissing-field-initializers -c "$arch/experimental/bootstrap_memory.c" -o "$work/bootstrap_memory.o"
for unit in pt64_core pt64_vm_range pt64_vm_arena pt64_vm_boot_image; do
    compile -Wall -Wextra -Wmissing-field-initializers -c "$vm/$unit.c" -o "$work/$unit.o"
done
compile -c minix/kernel/usermapped_data.c -o "$work/usermapped_data.o"
compile -c minix/lib/libexec/exec_elf.c -o "$work/exec_elf.o"
cat > "$work/embed.S" <<ASM
.section .rodata
.globl image_start,image_end
image_start: .incbin "$work/kernel-layout.elf"
image_end:
.section .note.GNU-stack,"",@progbits
ASM
compile -c "$work/embed.S" -o "$work/embed.o"
compile -Wall -Wextra -Wmissing-field-initializers -c releasetools/test_x86_native_loader.c -o "$work/client.o"
compile -Wall -Wextra -Wmissing-field-initializers -fshort-wchar -DGNU_EFI_USE_MS_ABI -I sys/external/bsd/gnu-efi/dist/inc -c releasetools/test_x86_native_efi_finish.c -o "$work/efi-client.o"
"$target_ld" -m "$mode" -r "$work/native_loader.o" "$work/native_bios_map.o" "$work/native_efi_finish.o" "$work/native_transfer.o" "$work/boot_memory.o" "$work/bootstrap_memory.o" -o "$work/loader.rel"
"${NM:-nm}" -u "$work/loader.rel" > "$work/imports"
if grep -E ' (amd64_loader_|amd64_native_loader_|amd64_bios_|amd64_bootstrap_inventory|amd64_boot_memory_plan)' "$work/imports"; then exit 1; fi
"${NM:-nm}" --defined-only "$work/loader.rel" > "$work/symbols"
for symbol in amd64_native_efi_finish amd64_native_loader_transfer amd64_loader_prepare amd64_loader_prepare_bios amd64_bios_owned_map amd64_loader_copy_kernel; do
    test "$(grep -Ec "[[:space:]]T[[:space:]]+$symbol$" "$work/symbols")" -eq 1
done
echo "PASS: $label ELF64 actual high-half linker contract, EFI map/exit/transfer and BIOS map adapter, no privileged execution"
if [ "$native_archive" = no ]; then
    "${CC:-cc}" -m64 -no-pie "$work/native_loader.o" "$work/boot_memory.o" "$work/bootstrap_memory.o" \
      "$work/native_efi_finish.o" "$work/native_transfer.o" "$work/efi-client.o" -o "$work/efi-client"
    "$work/efi-client"
    echo "PASS: actual EFI ACPI root checksum, XSDT/RSDT, absent/unreadable inventory (ordinary owned fixtures)"
    echo "PASS: actual EFI child catalog FADT/MADT, optional MCFG, checksums and ownership (ordinary owned fixtures)"
    echo "PASS: actual read-only ACPI FADT/MADT/MCFG resource table layouts (ordinary owned fixtures)"
    echo "PASS: actual EFI preparation rejects bad capacity/map/version or invalid input before ExitBootServices"
    "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections,--wrap=minix_amd64_cr3_switch \
      -Wl,-T,"$root/releasetools/x86_host_public_page.lds" "$work/usermapped_data.o" "$work/native_loader.o" \
      "$work/boot_memory.o" "$work/bootstrap_memory.o" "$work/boot_memory_publish.o" "$work/native_pre_entry.o" \
      "$work/boot_vm.o" "$work/boot_stack.o" "$work/native_vm_lookup.o" "$work/native_cr3.o" "$work/process.o" \
      "$work/pt64_core.o" "$work/pt64_vm_range.o" "$work/pt64_vm_arena.o" "$work/pt64_vm_boot_image.o" \
      "$work/exec_elf.o" "$work/native_bios_map.o" "$work/client.o" "$work/embed.o" -o "$work/client"
    "$work/client"
    echo 'PASS: actual linked ELF bytes/BSS, malformed segment and EFI bounds controls, supervisor aliases and real pre-entry through inhibited VM construction'
    echo 'PASS: actual Multiboot E820 ownership adapter, malformed and ambiguous map/claim controls, native high-half loader using BIOS memory inventory (no CPU transition)'
fi
