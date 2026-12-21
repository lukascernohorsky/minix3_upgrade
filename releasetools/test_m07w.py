#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/apic.c").read_text()

defs = '\n'.join(line for line in src.splitlines() if line.startswith(
    ('#define APIC_ICR_', '#define IS_SET', '#define IS_CLEAR')))
code = '''
#include <assert.h>
#include <stdint.h>
typedef uint32_t u32_t;
typedef uint16_t u16_t;
typedef uintptr_t phys_bytes;
#define vir2phys(p) ((uintptr_t)(p))
#define outb(x,y) ((void)0)
#define LAPIC_ICR1 0
#define LAPIC_ICR2 1
static unsigned regs[2], writes, inject, esr, delay;
static unsigned char cpuid2apicid[]={0,7};
static int phys_copy(uintptr_t a, uintptr_t b, unsigned n) {
    (void)a; (void)b; (void)n; return 0;
}
static int lapic_microsec_sleep(unsigned t) {(void)t; return 0;}
static unsigned lapic_errstatus(void) {
    unsigned status=esr; esr=0; return status;
}
''' + defs + '''
static unsigned lapic_read(unsigned i) {
    if (!i && delay && writes && writes==inject) {
        delay=0; return regs[0] | APIC_ICR_DELIVERY_PENDING;
    }
    return regs[i];
}
static void lapic_write(unsigned i, unsigned v) {
    regs[i]=v;
    if (!i && ++writes==inject) esr=4;
}
''' + src[src.index('int apic_send_startup_ipi('):src.index('#endif\n\n#ifndef CONFIG_SMP\nint apic_single_cpu_init')] + '''
int main(void) {
    for (unsigned pending=0;pending<2;pending++) {
        for (inject=0;inject<=2;inject++) {
            writes=0; delay=pending; esr=4;
            assert(apic_send_init_ipi(1,0x81000)==(inject ? -1 : 0));
            assert(writes==(inject ? inject : 2));
            writes=0; delay=pending; esr=4;
            assert(apic_send_startup_ipi(1,0x81000)==(inject ? -1 : 0));
            assert(writes==(inject ? inject : 2));
        }
    }
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07w host fixtures passed")
