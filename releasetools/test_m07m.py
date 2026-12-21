#!/usr/bin/env python3
"""Exercise the paged and unpaged i386 reset delays with host fixtures."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/arch_reset.c").read_text()
assert src.count("reset_delay(100);") == src.count("reset_delay(500);") == 2

start = re.search(r"(?m)^static\s+void\s+reset_delay_uncalibrated\s*\(", src)
end = re.search(r"(?m)^void\s+reset\s*\(void\)", src)
assert start and end and start.start() < end.start(), "reset delay helpers not found"
delay = src[start.start():end.start()]
common = '''
#include <assert.h>
#include <stdint.h>
static volatile unsigned pauses;
static void arch_pause(void) {pauses++;}
'''
paged = '''
typedef uint64_t u64_t;
static unsigned cpu_has_tsc, feature, cycles, step, reads;
static u64_t now;
#define _cpufeature(x) feature
static unsigned ms_2_cpu_time(unsigned ms) {return cycles*ms;}
static void read_tsc_64(u64_t *v) {reads++; *v=now; now+=step;}
''' + delay + '''
int main(void) {
    reset_delay(100); assert(!reads && pauses==100000);
    feature=1; reset_delay(100); assert(!reads && pauses==200000);
    cycles=1; step=1; now=UINT64_MAX-30; pauses=0;
    reset_delay(100); assert(pauses==100);
    step=0; pauses=0; cpu_has_tsc=1;
    reset_delay(500); assert(pauses==10000000);
}
'''
# No clock declarations or stubs may be needed on the unpaged path.
unpaged = '''
#define MINIX_RESET_UNPAGED 1
''' + delay + '''
int main(void) {
    reset_delay(100); assert(pauses==100000);
    reset_delay(500); assert(pauses==200000);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    for name, fixture in (("paged", paged), ("unpaged", unpaged)):
        exe = Path(tmp) / name
        subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                        "-O2", "-x", "c", "-", "-o", str(exe)],
                       input=common + fixture, text=True, check=True)
        subprocess.run([str(exe)], timeout=5, check=True)
print("m07m host fixtures passed (paged and unpaged)")
