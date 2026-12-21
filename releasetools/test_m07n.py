#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/apic.c").read_text()

arch = (root / "minix/kernel/arch/i386/arch_smp.c").read_text()
assert arch.index("!cpu_feature_apic_on_chip() || !discover_cpus()") < arch.index("lapic_addr = LOCAL_APIC_DEF_ADDR;")
header = (root / 'minix/kernel/arch/i386/apic.h').read_text()
assert 'hi_32 = (u32_t)bsp_lapic_id << 24;' in src
code = '''
#include <assert.h>
#include <stdint.h>
typedef uint32_t u32_t, vir_bytes, phys_bytes;
#define IOAPIC_REDIR_TABLE 16
#define APIC_ICR_INT_MASK (1U<<16)
''' + header[header.index('struct io_apic {'):header.index('EXTERN struct io_apic')] + '''
static struct io_apic io_apic[3];
static unsigned writes, reads;
static u32_t ioapic_read(unsigned addr, unsigned reg) {
    assert(addr == 2 && reg>=16 && reg<16+2*io_apic[1].pins);
    ++reads;
    return reg==16 ? APIC_ICR_INT_MASK : 0;
}
static void ioapic_write(unsigned addr, unsigned reg, unsigned value) {
    assert(addr==2 && reg>=18 && reg<16+2*io_apic[1].pins);
    assert(value==((reg&1) ? 0 : APIC_ICR_INT_MASK));
    ++writes;
}
''' + src[src.index('static void ioapic_disable(struct'):src.index('/* disables all IO APICs')] + \
    src[src.index('static int ioapic_range_valid'):src.index('static int acpi_get_ioapics')] + '''
int main(void) {
    struct io_apic *b=&io_apic[1];
    io_apic[0].pins=24; io_apic[0].paddr=1;
    b->addr=2; b->paddr=2; b->gsi_base=24;
    for (unsigned i=1;i<=120;i++) {
        b->pins=i; writes=reads=0;
        assert(ioapic_range_valid(io_apic,1));
        ioapic_disable(b);
        assert(reads==2*i && writes==2*(i-1));
    }
    b->pins=121; assert(!ioapic_range_valid(io_apic,1));
    b->pins=0; assert(!ioapic_range_valid(io_apic,1));
    b->pins=2; b->gsi_base=23; assert(!ioapic_range_valid(io_apic,1));
    b->gsi_base=UINT32_MAX; assert(!ioapic_range_valid(io_apic,1));
    b->gsi_base--; assert(ioapic_range_valid(io_apic,1));
    b->paddr=1; assert(!ioapic_range_valid(io_apic,1));
    io_apic[0].gsi_base=64; b->paddr=2; b->gsi_base=63;
    assert(!ioapic_range_valid(io_apic,1));
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07n host fixtures passed")
