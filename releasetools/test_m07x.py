#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/apic.c").read_text()

start = src.index('static void lapic_error_vector(')
setup = src.index('#ifdef CONFIG_SMP',src.index('int lapic_enable(unsigned cpu)\n{'))
idt = src[src.index('void apic_idt_init(const int reset)\n{'):]
assert idt.index('idt_copy_vectors(gate_table_common);',idt.index('is_bsp =')) < idt.index('lapic_error_vector(1);')
header = (root / 'minix/kernel/arch/i386/apic.h').read_text()
defs = '\n'.join(line for line in (header+'\n'+src).splitlines()
                 if line.startswith(('#define APIC_ERROR_INT_VECTOR', '#define APIC_ICR_INT_MASK')))
policy = src[setup:src.index('#endif',setup)+6]
code = '''
#include <assert.h>
typedef unsigned u32_t;
#define lapic_read(r) reg
#define lapic_write(r,v) (reg=(v))
static unsigned reg, bsp_cpu_id=2;
''' + defs + '\n' + src[start:src.index('\n}',start)+2] + '''
static void single(void) {
''' + policy + '''
}
#define CONFIG_SMP 1
static void multi(unsigned cpu) {
''' + policy + '''
}
int main(void) {
    reg=0x1001; single(); assert(reg==0x110fe);
    lapic_error_vector(1); assert(reg==0x10fe);
    multi(2); assert(reg==0x110fe);
    multi(0); assert(reg==0x10fe);
    reg=0x100ff; multi(1); assert(reg==0xfe);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07x host fixtures passed")
