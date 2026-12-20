#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/arch_smp.c").read_text()

code = '''
#include <stdio.h>
#include <stdint.h>
#include <assert.h>
typedef uint32_t u32_t;
enum { LAPIC_ICR1, LAPIC_ICR2, LAPIC_TIMER_CCR };
#define APIC_ICR_DELIVERY_PENDING 4096
#define APIC_ICR_DEST_FIELD 0
#define APIC_SMP_CPU_HALT_VECTOR 242
#define CPU_IS_READY 2
#define cpuid 0U
static unsigned ncpus, ready, disabled, writes, frozen, regs[3];
static unsigned lapic_addr, lapic_eoi_addr;
static unsigned char cpuid2apicid[] = {0, 254, 3};
static volatile int cpu_down;
#define barrier() ((void)0)
#define BKL_UNLOCK() ((void)0)
#define lapic_read(i) regs[i]
#define cpu_is_ready(i) (ready & (1U << (i)))
#define cpu_clear_flag(i,f) (ready &= ~(1U << (i)))
#define ioapic_disable_all() (++disabled)
#define lapic_disable() (++disabled)
static void lapic_set_timer_one_shot(unsigned us) {
    assert(us == 1000000); regs[LAPIC_TIMER_CCR] = 3;
}
static void arch_pause(void) {
    if (!frozen) --regs[LAPIC_TIMER_CCR];
}
static void lapic_write(unsigned reg, unsigned value) {
    regs[reg] = value;
    if (reg == LAPIC_ICR1) {
        assert(value == 242 && regs[LAPIC_ICR2] == 0xfe000000U);
        if (++writes == 1) cpu_down = 1;
    }
}
''' + src[src.index('static int stop_peer'):src.index('static void ap_finish_booting')] + '''
int main(void) {
    ncpus=3; ready=3;
    assert(smp_shutdown_aps() && ready==1 && disabled==2 && writes==1);
    ncpus=3; ready=3; disabled=0;
    assert(!smp_shutdown_aps() && ready==3 && !disabled && writes==2);
    regs[LAPIC_ICR1]=APIC_ICR_DELIVERY_PENDING;
    assert(!smp_shutdown_aps() && writes==2 && ncpus==3);
    frozen=1;
    assert(!smp_shutdown_aps() && writes==2 && !disabled);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07e host fixtures passed")
