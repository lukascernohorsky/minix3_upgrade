#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/arch_smp.c").read_text()

start = src.rindex('\n', 0, src.index('&biosresetvector, 0x467'))
end = src.index('NOT_REACHABLE;',start)
tail = src[start:end]
code = '''
#include <stdio.h>
#include <assert.h>
#include <setjmp.h>
static jmp_buf env;
static int stage;
static int restore(void) {stage=1; return 0;}
#define phys_copy(a,b,c) restore()
#define panic(msg) assert(0)
#define RTC_INDEX 1
#define RTC_IO 2
#define outb(port,value) do {assert(stage==(port)); stage++;} while(0)
static void reset(void) {assert(stage==3); longjmp(env,1);}
static void bsp_finish_booting(void) {assert(stage==3); stage=4;}
static void finish(unsigned cpu, unsigned ncpus) {
''' + ('int failed=0;' if 'if (failed)' in tail else '') + tail + '''
}
int main(void) {
    finish(3,3); assert(stage==4);
    if (!setjmp(env)) { finish(1,3); assert(0); }
    if (!setjmp(env)) { finish(0,2); assert(0); }
    finish(1,1); assert(stage==4);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07t host fixtures passed")
