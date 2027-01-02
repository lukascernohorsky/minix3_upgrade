vm=minix/servers/vm
mkdir -p "$out/native"
for file in minix/kernel/main.c \
    minix/kernel/proc.c \
    minix/kernel/table.c \
    minix/kernel/cpulocals.c \
    minix/kernel/system.c \
    minix/kernel/system/do_copy.c minix/kernel/system/do_safecopy.c minix/kernel/system/do_memset.c \
    minix/kernel/system/do_fork.c minix/kernel/system/do_runctl.c minix/kernel/system/do_clear.c minix/kernel/system/do_exec.c minix/kernel/system/do_schedctl.c minix/kernel/system/do_schedule.c minix/kernel/system/do_setalarm.c \
    minix/kernel/system/do_getinfo.c \
    minix/kernel/system/do_diagctl.c \
    minix/kernel/system/do_statectl.c minix/kernel/system/do_setgrant.c \
    minix/kernel/system/do_irqctl.c \
    minix/kernel/system/do_privctl.c \
    minix/kernel/system/do_vmctl.c \
    "$arch"/arch_do_vmctl.c \
    "$arch"/boot_copy.c \
    "$arch"/native_platform.c \
    "$arch"/native_kcall.S \
    minix/kernel/clock.c \
    minix/kernel/system/do_vtimer.c minix/kernel/system/do_times.c minix/kernel/system/do_stime.c minix/kernel/system/do_settime.c minix/lib/libtimers/tmrs_exp.c minix/lib/libtimers/tmrs_clr.c minix/lib/libtimers/tmrs_set.c \
    minix/kernel/usermapped_data.c \
    minix/kernel/interrupt.c \
    "$arch"/native_entry.S \
    "$arch"/pc.c "$arch"/native_clock.c "$arch"/native_context.c "$arch"/native_context_calls.c minix/lib/libsys/cpuavg.c \
    "$arch"/process.c \
    "$arch"/native_vm_lookup.c \
    "$arch"/native_cr3.c \
    "$arch"/boot_vm.c \
    "$arch"/boot_stack.c \
    "$arch"/boot_memory.c \
    "$arch"/boot_memory_publish.c \
    "$arch"/native_pre_entry.c \
    "$arch"/experimental/native_user_return.c \
    "$arch"/experimental/native_cpu_tables.c \
    "$arch"/experimental/native_cpu_tables_activate.S \
    "$vm"/arch/x86_64/pt64_core.c \
    "$vm"/arch/x86_64/pt64_vm_range.c \
    "$vm"/arch/x86_64/pt64_vm_arena.c \
    "$vm"/arch/x86_64/pt64_vm_boot_image.c \
    minix/lib/libexec/exec_elf.c common/lib/libc/arch/x86_64/string/memmove.S common/lib/libc/string/strcat.c "$src/string.c" "$src/kmain.c" "$src/gates.S"; do
    compile -I"$vm" -I"$vm/arch/x86_64" -Ilib/libc/include -ffunction-sections -fdata-sections \
        -mcmodel=kernel -fno-omit-frame-pointer -fno-pie -Wformat -Wformat-security -DMINIX_AMD64_VM_BOOT_TEST ${real_vm_entry_define:-} "$file" -o "$out/native/${file##*/}.o"
done
ld -m elf_x86_64 -z max-page-size=4096 --gc-sections -T "$arch/kernel.lds" "$out"/native/*.o -o "$esp/kernel"
sh "$src/check-userinfo-layout.sh" "$esp/kernel"
. "$src/vm-link.inc"
. "$src/user.inc"
