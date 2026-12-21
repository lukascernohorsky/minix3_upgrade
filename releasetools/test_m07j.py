#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/arch_clock.c").read_text()

apic = (root / 'minix/kernel/arch/i386/apic.c').read_text()
assert 'probe_ticks' not in apic
assert 'if (!apic_calibrate_clocks(cpu))' in apic
defs = '\n'.join(l for l in src.splitlines() if l.startswith(
    ('#define PIT2_', '#define CALIBRATION_MAX_CYCLES', '#define TIMER_FREQ')))
code = '''
#include <assert.h>
#include <stdint.h>
#include <stddef.h>
typedef uint32_t u32_t;
typedef uint64_t u64_t;
#define USE_APIC 1
enum {PORT_B, TIMER_MODE, TIMER2};
''' + defs + '''
static unsigned port=3, stuck, sample, previous, counts[2];
static u64_t step=50000000, now;
static unsigned inb(unsigned reg) {
    assert(reg==PORT_B);
    return port | ((port & 1) && !stuck ? PIT2_OUT : 0);
}
static void outb(unsigned reg, unsigned v) {if(reg==PORT_B) port=v & 3;}
static void read_tsc_64(u64_t *v) {*v=now; now+=step;}
#define lapic_read(reg) counts[sample++ % 2]
''' + src[src.index('static int\npit2_wait'):src.index('static int\nestimate_cpu_freq(void)')] + '''
int main(void) {
    u64_t freq;
    u32_t hz=0;
    counts[0]=300000000; counts[1]=250000000;
    assert(!estimate_cpu_freq_pit2(&freq,&hz) && port==3);
    assert(hz==50000000ULL*TIMER_FREQ/PIT2_COUNT && hz==freq);
    counts[1]=275000000;
    assert(!estimate_cpu_freq_pit2(&freq,&hz));
    assert(hz==25000000ULL*TIMER_FREQ/PIT2_COUNT);
    previous=hz;
    counts[1]=1;
    assert(estimate_cpu_freq_pit2(&freq,&hz) && hz==previous);
    counts[1]=counts[0];
    assert(estimate_cpu_freq_pit2(&freq,&hz) && port==3);
    assert(!estimate_cpu_freq_pit2(&freq,NULL));
    stuck=1;
    assert(estimate_cpu_freq_pit2(&freq,&hz) && port==3 && hz==previous);
    step=0; stuck=0;
    assert(estimate_cpu_freq_pit2(&freq,NULL) && port==3);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07j host fixtures passed")
