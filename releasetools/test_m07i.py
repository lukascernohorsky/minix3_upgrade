#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/apic.c").read_text()

code = '''
#include <assert.h>
#include <stdint.h>
typedef uint32_t u32_t;
#define cpuid 0
static unsigned lapic_bus_freq[1], counter, frozen, armed;
static int config_apic_timer_x=1;
#define lapic_read(i) counter
static void lapic_set_timer_one_shot(unsigned count) {armed++; counter=count;}
static void arch_pause(void) {if(!frozen) --counter;}
''' + src[src.index('int lapic_microsec_sleep(unsigned count)\n{'):src.index('static  u32_t lapic_errstatus(void)\n{')] + '''
int main(void) {
    assert(!lapic_microsec_sleep(0) && !armed);
    assert(lapic_microsec_sleep(200)==-1 && !armed);
    lapic_bus_freq[0]=1000000000U;
    assert(lapic_microsec_sleep(5000000)==-1 && !armed);
    assert(!lapic_microsec_sleep(200) && armed==1 && !counter);
    frozen=1;
    assert(lapic_microsec_sleep(10000)==-1 && armed==2);
    config_apic_timer_x=0;
    assert(lapic_microsec_sleep(200)==-1 && armed==2);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07i host fixtures passed")
