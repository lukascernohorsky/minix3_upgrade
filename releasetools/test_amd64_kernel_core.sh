#!/bin/sh
# Compile real kernel units against installed native headers. Retain the
# unresolved inventory so object success cannot be mistaken for a boot.
set -eu
headers=$(cd "$1/ELF64" && pwd)
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
arch=minix/kernel/arch/x86_64
failed=0
compile() {
    cc -m64 -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D__kernel__ \
        -std=gnu99 -ffreestanding -U_FORTIFY_SOURCE -O2 -ffunction-sections -fdata-sections -Werror -fno-stack-protector \
        -fno-builtin -mno-red-zone -mgeneral-regs-only -fno-pie \
        -nostdinc -I"$headers" -isystem "$(cc -print-file-name=include)" \
        -Iminix -I"$arch" -I"$arch/include" -Iminix/servers/vm -Iminix/servers/vm/arch/x86_64 -Ilib/libc/include -c "$1" -o "$2"
}
# The four pending ABI units remain visible in the unresolved inventory.
calls=$(sed -n '/^\.if/q; s/^[[:space:]]*\(do_[a-z_]*\)\.c.*/system\/\1/p' minix/kernel/system/Makefile.inc)
for unit in main table cpulocals interrupt clock debug arch/x86_64/pc arch/x86_64/native_clock arch/x86_64/native_context arch/x86_64/native_helpers arch/x86_64/native_stacktrace arch/x86_64/native_reset arch/x86_64/process \
    arch/x86_64/native_platform arch/x86_64/experimental/native_cpu_tables arch/x86_64/experimental/native_user_return arch/x86_64/boot_copy arch/x86_64/native_vm_lookup arch/x86_64/arch_do_vmctl arch/x86_64/native_cr3 arch/x86_64/boot_vm arch/x86_64/boot_stack arch/x86_64/boot_memory arch/x86_64/boot_memory_publish arch/x86_64/native_pre_entry \
    proc system utility usermapped_data profile system/do_sprofile $calls; do
    case "$unit" in
        system/do_trace|system/do_mcontext|system/do_sigsend|system/do_sigreturn)
            echo "PENDING: $unit"; continue ;;
    esac
    if ! compile "minix/kernel/$unit.c" "$work/${unit##*/}.o"; then
        failed=1
    else
        echo "PASS: AMD64 kernel $unit.o"
    fi
done
for unit in pt64_core pt64_vm_range pt64_vm_arena pt64_vm_boot_image; do
    compile "minix/servers/vm/arch/x86_64/$unit.c" "$work/$unit.o"
    echo "PASS: AMD64 kernel shared $unit.o"
done
compile "$arch/native_entry.S" "$work/native_entry.o"
compile "$arch/native_kcall.S" "$work/native_kcall.o"
compile "$arch/experimental/native_cpu_tables_activate.S" "$work/native_cpu_tables_activate.o"
echo "PASS: AMD64 kernel native_entry.o"
compile minix/lib/libexec/exec_elf.c "$work/exec_elf.o"
echo "PASS: AMD64 kernel shared exec_elf.o"
test "$failed" = 0
ld -m elf_x86_64 -r "$work"/*.o -o "$work/core.rel"
nm -u "$work/core.rel" > "$work/core-imports"
cat "$work/core-imports"
if grep -Eq " (amd64_kernel_pre_entry|__k_unpaged_kmain|arch_do_vmctl|arch_boot_proc|vm_lookup|vm_lookup_range|umap_virtual|minix_amd64_cr3_switch|pt64_vm_load_boot_module|minix_stack_build_at|libexec_native_prepare_image)$" "$work/core-imports"; then exit 1; fi
nm --defined-only "$work/core.rel" | grep -E ' T (__k_unpaged_)?kmain$'
nm --defined-only "$work/core.rel" > "$work/core-symbols"
if grep -Eq " (test_gate|amd64_test_tables|amd64_test_vm_ready)$" "$work/core-imports"; then exit 1; fi
for symbol in amd64_native_irq0 boot_cpu_init_timer timer_int_handler amd64_boot_enter amd64_boot_resume prot_init arch_init arch_post_init read_tsc_64 amd64_boot_fault minix_amd64_activate_cpu_tables amd64_native_kernel_entry amd64_native_ipc amd64_native_kcall amd64_boot_dispatch_kcall amd64_kernel_pre_entry amd64_kernel_boot_vm_configure arch_boot_proc; do
    test "$(grep -Ec "[[:space:]]T[[:space:]]+$symbol$" "$work/core-symbols")" -eq 1
done
echo "PASS: actual ELF64 relocatable kernel entry, pre-entry, initial VM configuration and core symbols resolved"
# Test the production walker using only an inert local frame array.
compile releasetools/test_amd64_native_stacktrace.c "$work/trace-test.o"
cc -no-pie -Wl,--gc-sections "$work/trace-test.o" "$work/native_stacktrace.o" -o "$work/check-trace"
"$work/check-trace"
echo "PASS: actual native bounded frame traversal, checked reader refusal and finite trace limit"
# Test the production PC policy/ordering using inert local port callbacks.
# The privileged reset/halt routines are never called on the host.
compile releasetools/test_amd64_pc_shutdown.c "$work/pc-test.o"
cc -no-pie -Wl,--gc-sections "$work/pc-test.o" "$work/native_reset.o" -o "$work/check-pc"
"$work/check-pc"
echo "PASS: actual native PC shutdown mode, reset sequence and poweroff compatibility command (inert port fixture)"
if [ -n "${NBMAKE:-}" ]; then
    sh releasetools/test_amd64_kernel_support.sh "$NBMAKE" "$(dirname "$headers")" "$work/core.rel"
else
    echo "PENDING: AMD64 kernel support archive gate (set NBMAKE to the production make tool)"
fi
compile minix/lib/libsys/cpuavg.c "$work/cpuavg.o"
compile releasetools/amd64_proc_init.c "$work/test.o"
cc -no-pie -Wl,--gc-sections,--wrap=enqueue,--wrap=dequeue "$work/do_exec.o" "$work/do_fork.o" "$work/cpuavg.o" "$work/test.o" "$work/proc.o" "$work/table.o" "$work/cpulocals.o" "$work/process.o" "$work/do_vmctl.o" "$work/system.o" "$work/native_vm_lookup.o" "$work/arch_do_vmctl.o" "$work/native_cr3.o" "$work/boot_vm.o" "$work/pt64_vm_arena.o" "$work/pt64_vm_range.o" "$work/pt64_core.o" "$work/usermapped_data.o" -o "$work/check"
"$work/check"
echo "PASS: proc_init, slot ownership and 64-bit IPC secondary return and exec registers, native root metadata fork/exec lifecycle, common VMCTL authorization and inhibited release gates"
sed -e '/const uint32_t forkflags = /d' -e 's/if(forkflags \& PFF_VMINHIBIT)/if(m_ptr->m_lsys_krn_sys_fork.flags \& PFF_VMINHIBIT)/' \
    minix/kernel/system/do_fork.c > "$work/do_fork_old.c"
! cmp -s minix/kernel/system/do_fork.c "$work/do_fork_old.c"
compile "$work/do_fork_old.c" "$work/do_fork_old.o"
cc -no-pie -Wl,--gc-sections,--wrap=enqueue,--wrap=dequeue "$work/do_exec.o" \
    "$work/do_fork_old.o" "$work/cpuavg.o" "$work/test.o" "$work/proc.o" "$work/table.o" \
    "$work/cpulocals.o" "$work/process.o" "$work/do_vmctl.o" "$work/system.o" "$work/native_vm_lookup.o" "$work/arch_do_vmctl.o" "$work/native_cr3.o" "$work/boot_vm.o" "$work/pt64_vm_arena.o" "$work/pt64_vm_range.o" "$work/pt64_core.o" "$work/usermapped_data.o" -o "$work/check-old"
if "$work/check-old"; then exit 1; else rc=$?; fi
test "$rc" = 21
echo "PASS: actual historical SYS_FORK response overlap loses requested inhibit and creates unrequested inhibit"
compile releasetools/amd64_boot_scheduler.c "$work/scheduler-test.o"
# Use the actual bounded NetBSD string routine for the real debug object.
# The same provider is built by NBMake in the kernel support archive.
compile common/lib/libc/string/strlcat.c "$work/debug-strlcat.o"
for unit in tmrs_clr tmrs_exp tmrs_set; do
    compile "minix/lib/libtimers/$unit.c" "$work/$unit.o"
done
cc -no-pie -Wl,--gc-sections "$work/scheduler-test.o" "$work/native_clock.o" \
    "$work/native_platform.o" "$work/proc.o" "$work/table.o" "$work/cpulocals.o" \
    "$work/process.o" "$work/system.o" "$work/do_schedctl.o" "$work/do_schedule.o" \
    "$work/do_privctl.o" "$work/cpuavg.o" "$work/clock.o" "$work/usermapped_data.o" \
    "$work/tmrs_clr.o" "$work/tmrs_exp.o" "$work/tmrs_set.o" \
    "$work/debug.o" "$work/debug-strlcat.o" -o "$work/check-scheduler"
"$work/check-scheduler" > "$work/scheduler-output"
grep -Fx '42: probe 42 prio 3 time 4/5 cycles 0x1234567800000042 cpu  0 pdbr 0x100000123000 rts RTS_NO_PRIV  misc MF_REPLY_PEND  sched KERNEL no sigmgr' "$work/scheduler-output"
echo "PASS: actual common SYS_SCHEDCTL/SYS_SCHEDULE/SYS_PRIV_ALLOW, native quantum charges and FIFO rotation (host hardware calibration fixture)"
