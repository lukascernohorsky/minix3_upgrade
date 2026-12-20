#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/apic.c").read_text()

arch = (root / "minix/kernel/arch/i386/arch_smp.c").read_text()
assert "if (phys_copy((phys_bytes)trampoline," in arch
assert "if (phys_copy((phys_bytes)&__ap_id," in arch
defs = '\n'.join(line for line in src.splitlines() if line.startswith(
    ('#define APIC_ICR_', '#define IS_SET', '#define IS_CLEAR')))
code = '''
#include <assert.h>
#include <stdint.h>
#include <string.h>
typedef uint32_t u32_t;
typedef uintptr_t phys_bytes;
#define vir2phys(p) ((uintptr_t)(p))
#define outb(x,y) ((void)0)
#define LAPIC_ICR1 0
#define LAPIC_ICR2 1
#define lapic_read(i) regs[i]
static unsigned lapic_errstatus(void) {return 0;}
static unsigned char cpuid2apicid[] = {0, 7};
static unsigned writes, stuck, vector, trace[8], regs[2];
static int phys_copy(uintptr_t from, uintptr_t to, unsigned size) {
    assert(to==0x467 && size==4); memcpy(&vector,(void *)from,4); return 0;
}
static int lapic_microsec_sleep(unsigned usec) {
    assert(usec==200 || usec==10000); return 0;
}
''' + defs + '''
static void lapic_write(unsigned i, unsigned v) {
    regs[i]=v;
    if (i==0) {
        trace[writes++]=v;
        if (stuck==writes) regs[i] |= APIC_ICR_DELIVERY_PENDING;
    }
}
''' + src[src.index('int apic_send_startup_ipi('):src.index('#endif\n\n#ifndef CONFIG_SMP\nint apic_single_cpu_init')] + '''
int main(void) {
    assert(apic_send_init_ipi(1,0x81001) == -1);
    assert(apic_send_init_ipi(1,0x100000) == -1);
    assert(!writes && !vector);
    assert(!apic_send_init_ipi(1,0x81000));
    assert(vector == 0x81000000U && regs[1]==0x07000000U);
    assert(trace[0]==0xc500 && trace[1]==0x88500);
    assert(!apic_send_startup_ipi(1,0x81000));
    assert(trace[2]==0x4681 && trace[3]==0x4681);
    for (stuck=1;stuck<=2;stuck++) {
        writes=regs[0]=0;
        assert(apic_send_init_ipi(1,0x81000)==-1 && writes==stuck);
        assert(apic_send_startup_ipi(1,0x81000)==-1 && writes==stuck);
        writes=regs[0]=0;
        assert(apic_send_startup_ipi(1,0x81000)==-1 && writes==stuck);
    }
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07f host fixtures passed")
