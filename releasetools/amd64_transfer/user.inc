mkdir -p "$out/user"
for file in "$src/vm.S" "$src/vm.c" "$src/string.c" "$vm/utility.c" "$vm/alloc.c" \
    "$vm/main.c" "$vm/acl.c" "$vm/region.c" "$vm/exit.c" "$vm/regionavl.c" \
    "$vm/arch/x86_64/pagetable.c" "$vm/arch/x86_64/pt64_vm_arena.c" "$vm/arch/x86_64/pt64_vm_range.c" "$vm/arch/x86_64/pt64_core.c" \
    "$vm/arch/x86_64/pt64_vm_boot_image.c" minix/lib/libexec/exec_elf.c "$arch/boot_stack.c" \
    minix/lib/libsys/sys_times.c minix/lib/libsys/sys_physcopy.c minix/lib/libsys/sys_memset.c minix/lib/libsys/kernel_call.c minix/lib/libsys/sys_getinfo.c minix/lib/libsys/sys_vmctl.c \
    minix/lib/libc/sys/init.c minix/lib/libc/arch/x86_64/_ipc.S \
    minix/lib/libc/arch/x86_64/_do_kernel_call_intr.S; do
    # This independent freestanding fixture has no production allocator.
    # The real service image is compiled separately without this flag.
    compile -U__kernel__ -D_SYSTEM=1 -DMINIX_AMD64_VM_BOOT_FIXTURE=1 -Ilib/libc/include -iquote "$vm" -iquote "$vm/arch/x86_64" -ffunction-sections \
        -fdata-sections -fno-pie "$file" -o "$out/user/${file##*/}.o"
done
ld -m elf_x86_64 -z max-page-size=4096 --gc-sections --fatal-warnings -T "$src/vm.lds" "$out"/user/*.o -o "$esp/vm"
compile -fno-pie "$src/service.S" -o "$out/service.o"
ld -m elf_x86_64 -z max-page-size=4096 --fatal-warnings -T "$src/vm.lds" "$out/service.o" -o "$esp/rs"
# The other slots exercise admission only. Privileges and quantum must
# remain withheld, so none may execute this RS-specific entry point.
for name in ds pm sched vfs memory tty mib pfs mfs; do
    cp "$esp/rs" "$esp/$name"
done
# A 1 MiB BSS forces a fragmented image beyond the firmware span limit.
compile -fno-pie -DLARGE_BOOT_IMAGE "$src/service.S" -o "$out/large.o"
ld -m elf_x86_64 -z max-page-size=4096 --fatal-warnings -T "$src/vm.lds" "$out/large.o" -o "$esp/init"
