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
typedef uint64_t u64_t;
''' + src[src.index('static u32_t lapic_count'):src.index('void lapic_set_timer_one_shot(const u32_t usec)\n{')] + '''
int main(void) {
    unsigned v[]={0,1,2,60,1000000,1000000000,0xffffffffU};
    for (unsigned i=0;i<7;i++)
    for (unsigned j=0;j<7;j++)
    for (unsigned k=0;k<7;k++)
    for (unsigned m=0;m<7;m++) {
        unsigned a=v[i], b=v[j], d=v[k];
        int x=v[m] & 0x7fffffff;
        __uint128_t ref=d ? ((__uint128_t)a*b*x+d-1)/d : 0;
        assert(lapic_count(a,b,d,x)==(ref>UINT32_MAX ? UINT32_MAX : (u32_t)ref));
    }
    assert(lapic_count(1000000000,5000000,1000000,1)==UINT32_MAX);
    assert(lapic_count(1000000,1,1000000,-1)==0);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07k host fixtures passed")
