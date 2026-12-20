#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/system/do_getinfo.c").read_text()

case = src[src.index('    case GET_NCPUONLINE:'):src.index('    case GET_MACHINE:')]
mib = (root / 'minix/servers/mib/hw.c').read_text()
assert 'sys_getncpuonline(&ncpuonline)' in mib
code = '''
#include <assert.h>
#include <stdint.h>
#include <stddef.h>
#define GET_NCPUONLINE 26
#define vir_bytes uintptr_t
static unsigned ncpus, ready;
#define cpu_is_ready(i) (ready & (1U << (i)))
'''
for name, mode in [('up', '#undef CONFIG_SMP'), ('smp', '#define CONFIG_SMP 1')]:
    code += mode + '\nstatic int ' + name + '''(void) {
    int online;
    size_t length;
    vir_bytes src_vir;
    switch (GET_NCPUONLINE) {
''' + case + '''
    }
    assert(length == sizeof(int));
    return *(int *)src_vir;
}
'''
code += '''
int main(void) {
    assert(up()==1);
    ncpus = 8; ready = 0xff; assert(smp()==8);
    ready = 0x81; assert(smp()==2);
    ncpus = 4; assert(smp()==1);
    ready = 0; assert(smp()==0);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07d host fixtures passed")
