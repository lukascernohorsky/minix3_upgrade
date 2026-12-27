mkdir -p "$out/user"
for file in "$src/vm.S" "$src/vm.c" "$src/string.c" "$vm/utility.c" "$vm/alloc.c" \
    "$vm/main.c" "$vm/acl.c" "$vm/region.c" "$vm/exit.c" "$vm/regionavl.c" \
    "$vm/arch/x86_64/pagetable.c" "$vm/arch/x86_64/pt64_vm_arena.c" "$vm/arch/x86_64/pt64_vm_range.c" "$vm/arch/x86_64/pt64_core.c" \
    minix/lib/libsys/sys_memset.c minix/lib/libsys/kernel_call.c minix/lib/libsys/sys_getinfo.c minix/lib/libsys/sys_vmctl.c \
    minix/lib/libc/sys/init.c minix/lib/libc/arch/x86_64/_ipc.S \
    minix/lib/libc/arch/x86_64/_do_kernel_call_intr.S; do
    compile -U__kernel__ -D_SYSTEM=1 -iquote "$vm" -iquote "$vm/arch/x86_64" -ffunction-sections \
        -fdata-sections -fno-pie "$file" -o "$out/user/${file##*/}.o"
done
ld -m elf_x86_64 -z max-page-size=4096 --gc-sections --fatal-warnings -T "$src/vm.lds" "$out"/user/*.o -o "$esp/vm"
