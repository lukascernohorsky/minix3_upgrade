#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/protect.c").read_text()

arch = (root / 'minix/kernel/arch/i386/arch_smp.c').read_text()
loop = arch[arch.index('static void tss_init_all'):arch.index('\n}',arch.index('static void tss_init_all'))]
assert 'tss_prepare(cpu,' in loop and 'tss_init(' not in loop
assert 'tss_load_local(booting_cpu);' in src
assert arch.index('tss_init_all();') < arch.index('tss_load_local(bsp_cpu_id);') < arch.index('switch_k_stack((char *)get_k_stack_top(bsp_cpu_id)')
start = src.index('static void local_ipc_init(')
assert 'ia32_msr_write' not in src[src.index('int tss_prepare('):start]
code = '''
#include <assert.h>
typedef unsigned u32_t;
#define CONFIG_MAX_CPUS 8
#define MKF_I386_INTEL_SYSENTER 1
#define MKF_I386_AMD_SYSCALL 2
#define INTEL_MSR_SYSENTER_CS 0
#define INTEL_MSR_SYSENTER_ESP 1
#define INTEL_MSR_SYSENTER_EIP 2
#define AMD_MSR_EFER 3
#define AMD_MSR_STAR 4
#define AMD_EFER_SCE 1
#define KERN_CS_SELECTOR 8
#define USER_CS_SELECTOR 24
#define TSS_SELECTOR(c) ((c)+8)
#define ipc_entry_sysenter 99
enum { ipc_entry_syscall_cpu0=100, ipc_entry_syscall_cpu1, ipc_entry_syscall_cpu2,
       ipc_entry_syscall_cpu3, ipc_entry_syscall_cpu4, ipc_entry_syscall_cpu5,
       ipc_entry_syscall_cpu6, ipc_entry_syscall_cpu7 };
static struct tss_s {unsigned sp0;} tss[8];
static unsigned current, minix_feature_flags, regs[8][5], tr[8];
#define ia32_msr_read(r,h,l) do {*(h)=0; *(l)=regs[current][r];} while(0)
#define ia32_msr_write(r,h,l) do {(void)(h); regs[current][r]=(l);} while(0)
#define x86_ltr(s) (tr[current]=(s))
static int tss_prepare(unsigned cpu, void *stack) {
    tss[cpu].sp0=*(unsigned *)stack; return TSS_SELECTOR(cpu);
}
''' + src[start:src.index('phys_bytes init_segdesc',start)] + '''
int main(void) {
    unsigned stack=42;
    for (unsigned i=0;i<8;i++) tss[i].sp0=200+i;
    minix_feature_flags=1;
    current=3; tss_load_local(3);
    assert(regs[3][1]==203 && tr[3]==11 && !regs[0][1]);
    current=0; tss_load_local(0);
    assert(regs[0][1]==200 && tr[0]==8 && regs[3][1]==203);
    assert(tss_init(0,&stack)==8 && regs[0][1]==42);
    minix_feature_flags=2;
    for(current=0;current<8;current++) tss_load_local(current);
    for(current=0;current<8;current++)
        assert(regs[current][3]==1 && regs[current][4]==100+current);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07v host fixtures passed")
