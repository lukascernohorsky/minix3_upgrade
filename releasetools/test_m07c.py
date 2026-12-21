#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/arch_smp.c").read_text()

assert 'memcpy(&__ap_idt_tab, idt, sizeof(idt))' in src
assert 'bsp = logical_cpu(apicid());' in src and 'if (bsp < 0)' in src
code = '''
#include <stdio.h>
#include <assert.h>
#define CONFIG_MAX_CPUS 4
static unsigned ncpus, pos;
struct acpi_madt_lapic { unsigned char apic_id; };
static struct acpi_madt_lapic entries[] = {{255},{254},{2},{2},{0},{128},{3}};
static struct acpi_madt_lapic *acpi_get_lapic_next(void) {
    return pos < sizeof(entries)/sizeof(entries[0]) ? &entries[pos++] : NULL;
}
''' + src[src.index('#define APIC_BROADCAST_ID'):src.index('SPINLOCK_DEFINE')] + \
    src[src.index('static int logical_cpu'):src.index('void smp_init (')] + '''
int main(void) {
    assert(logical_cpu(0) == -1);
    assert(discover_cpus() == 4);
    assert(logical_cpu(254)==0 && logical_cpu(2)==1);
    assert(logical_cpu(0)==2 && logical_cpu(128)==3);
    assert(logical_cpu(255)==-1 && logical_cpu(3)==-1);
    ncpus = 0;
    assert(discover_cpus() == 1 && logical_cpu(3)==0);
    ncpus = 0;
    assert(!discover_cpus());
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07c host fixtures passed")
