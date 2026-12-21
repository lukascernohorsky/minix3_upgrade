#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/protect.c").read_text()

boot = src[src.index('void prot_init(void)'):]
assert boot.index('idt_init();') < boot.index('prot_load_selectors();')
start = src.index('void prot_load_selectors(void)')
code = '''
#include <assert.h>
static int reloads, gate, booting_cpu;
#define x86_lgdt(x) ((void)0)
#define idt_init() (gate=0)
#define idt_reload() (reloads++)
#define x86_lldt(x) ((void)0)
#define x86_ltr(x) ((void)0)
#define tss_load_local(x) ((void)0)
#define x86_load_kerncs() ((void)0)
#define x86_load_ds(x) ((void)0)
#define x86_load_es(x) ((void)0)
#define x86_load_fs(x) ((void)0)
#define x86_load_gs(x) ((void)0)
#define x86_load_ss(x) ((void)0)
''' + src[start:src.index('\n}',start)+2] + '''
int main(void) {
    gate=0x50;
    for (booting_cpu=0; booting_cpu<4; booting_cpu++)
        prot_load_selectors();
    assert(gate==0x50 && reloads==4);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07u host fixtures passed")
