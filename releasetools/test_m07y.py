#!/usr/bin/env python3
"""Exercise the i386 AP boot hand-off with separate bootstrap and VM CR3."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/arch_smp.c").read_text()
start = src.index("static void ap_finish_booting(void)")
end = src.index("\nvoid smp_ap_boot(void)", start)
code = """#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
struct proc { unsigned cr3; };
static struct proc vm = { 0x3000 }, idle_proc, *proc_ptr, *bill_ptr;
static unsigned cr3 = 0x1000, cpuid = 3, ap_cpu_ready, system_hz = 100;
static int boot_lock, bkl;
enum { VM_PROC_NR = 0 };
#define barrier() ((void)0)
#define NOT_REACHABLE abort()
#define get_cpulocal_var(x) (x)
#define get_cpulocal_var_ptr(x) (&(x))
#define panic(...) abort()
static struct proc *proc_addr(unsigned nr) {
    assert(nr == VM_PROC_NR); return &vm;
}
static void spinlock_lock(int *lock) {
    assert(ap_cpu_ready == cpuid); *lock = 1;
}
static void BKL_LOCK(void) {
    assert(boot_lock && cr3 == 0x1000); bkl = 1;
}
static void switch_address_space(struct proc *p) {
    assert(bkl && p == &vm); cr3 = p->cr3;
}
static void cpu_identify(void) { assert(bkl); }
static int lapic_enable(unsigned cpu) {
    assert(cpu == cpuid && bkl && cr3 == vm.cr3); return 1;
}
static void fpu_init(void) { assert(cr3 == vm.cr3); }
static int app_cpu_init_timer(unsigned freq) {
    assert(freq == system_hz && cr3 == vm.cr3); return 0;
}
static void ap_boot_finished(unsigned cpu) {
    assert(cpu == cpuid && cr3 == vm.cr3 && proc_ptr == &idle_proc);
}
static void spinlock_unlock(int *lock) { assert(*lock); *lock = 0; }
static void switch_to_user(void) {
    assert(!boot_lock && bill_ptr == &idle_proc); exit(0);
}
""" + src[start:end] + """
int main(void) { ap_finish_booting(); return 1; }
"""

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=c99", "-Wall", "-Wextra", "-Werror",
                    "-Wno-unused-function", "-O2", "-x", "c", "-", "-o",
                    str(exe)], input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07y AP paging hand-off passed")
