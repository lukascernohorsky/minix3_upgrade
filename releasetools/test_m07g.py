#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/smp.c").read_text()

arch = (root / 'minix/kernel/arch/i386/arch_smp.c').read_text()
assert 'if (!polls || !intervals)' in arch
assert 'if (failed)\n\t\treset();' in arch
code = '''
#include <stdint.h>
#include <setjmp.h>
#include <stdio.h>
#include <assert.h>
#define CONFIG_MAX_CPUS 8
typedef uint64_t u64_t;
static volatile unsigned ap_cpus_booted;
static struct {unsigned val;} big_kernel_lock;
static unsigned time_now, release;
static jmp_buf escaped;
static void reset(void) {longjmp(escaped, 1);}
static void read_tsc_64(u64_t *t) {*t=time_now;}
static u64_t ms_2_cpu_time(unsigned ms) {return ms;}
static void arch_pause(void) {
    time_now += 1000;
    if (release && time_now == 2000) {
        ap_cpus_booted = 3;
        big_kernel_lock.val = 0;
    }
}
#define barrier() __sync_synchronize()
''' + src[src.index('static u64_t boot_cycles'):src.index('void wait_for_APs_to_finish_booting')] + '''
int main(void) {
    release=1; big_kernel_lock.val=1;
    wait_for_boot_lock(3);
    assert(time_now==2000 && big_kernel_lock.val==1);
    release=0;
    if (!setjmp(escaped)) {wait_for_boot_lock(3); assert(0);}
    assert(time_now==12000);
    big_kernel_lock.val=0;
    if (!setjmp(escaped)) {wait_for_boot_lock(4); assert(0);}
    assert(time_now==22000 && big_kernel_lock.val==0);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07g host fixtures passed")
