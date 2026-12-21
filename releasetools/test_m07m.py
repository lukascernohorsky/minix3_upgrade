#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/arch_reset.c").read_text()

assert src.count('reset_delay(100);') == src.count('reset_delay(500);') == 2
code = '''
#include <assert.h>
#include <stdint.h>
typedef uint64_t u64_t;
static unsigned cpu_has_tsc, feature, cycles, step, reads;
static volatile unsigned pauses;
static u64_t now;
#define _cpufeature(x) feature
static unsigned ms_2_cpu_time(unsigned ms) {return cycles*ms;}
static void arch_pause(void) {pauses++;}
static void read_tsc_64(u64_t *v) {reads++; *v=now; now+=step;}
''' + src[src.index('static void reset_delay'):src.index('void\nreset(void)')] + '''
int main(void) {
    reset_delay(100); assert(!reads && pauses==100000);
    feature=1; reset_delay(100); assert(!reads);
    cycles=1; step=1; now=UINT64_MAX-30; pauses=0;
    reset_delay(100); assert(pauses==100);
    step=0; pauses=0; cpu_has_tsc=1;
    reset_delay(500); assert(pauses==10000000);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07m host fixtures passed")
