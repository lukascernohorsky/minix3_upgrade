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
typedef uint32_t u32_t, reg_t;
#define NR_IRQ_VECTORS 64
#define APIC_ICR_TRIGGER (1U<<15)
#define APIC_ICR_INT_MASK (1U<<16)
#define APIC_ICR_VECTOR 255U
#define IOAPIC_REDIR_TABLE 16
#define __unused __attribute__((unused))
static unsigned ioapic_enabled=1, ack, pic_ack, reads, writes, mock_tmr, entry, saved[2];
struct io_apic {unsigned addr;};
#define apic_read_tmr_vector(v) mock_tmr
#define apic_eoi() (++ack)
static void irq_8259_eoi(int irq) {assert(irq==5); ++pic_ack;}
static unsigned ioapic_read(unsigned addr,unsigned reg) {
    assert(addr==9 && reg==22); ++reads; return entry;
}
static void ioapic_write(unsigned addr,unsigned reg,unsigned v) {
    assert(addr==9 && reg==22 && writes<2); saved[writes++]=v;
}
''' + src[src.index('struct irq;'):src.index('static struct irq io_apic_irq')]+ '''
static struct irq io_apic_irq[NR_IRQ_VECTORS];
''' + src[src.index('#define lapic_test_delivery_val'):src.index('void ioapic_set_id(')] + '''
int main(void) {
    struct io_apic chip={9};
    struct irq *route=&io_apic_irq[3];
    ioapic_eoi(-1); ioapic_eoi(64); ioapic_eoi(3);
    route->ioa=&chip; ioapic_eoi(3);
    route->eoi=ioapic_eoi_edge; ioapic_eoi(3);
    assert(ack==5 && !reads && !writes);
    route->eoi=ioapic_eoi_level; route->pin=3; route->vector=63;
    mock_tmr=1U<<31; ioapic_eoi(3);
    assert(ack==6 && !reads);
    mock_tmr=0;
    for (unsigned i=0;i<2;i++) {
        entry=63|APIC_ICR_TRIGGER|(1U<<13)|(i<<16);
        writes=0; ioapic_eoi(3);
        assert(writes==2 && saved[1]==entry);
        assert(saved[0]==((entry|APIC_ICR_INT_MASK)&~APIC_ICR_TRIGGER));
    }
    writes=0; entry=APIC_ICR_TRIGGER|62; ioapic_eoi(3);
    entry=63; ioapic_eoi(3); assert(!writes && ack==10);
    ioapic_enabled=0; ioapic_eoi(5); assert(pic_ack==1 && ack==10);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07o host fixtures passed")
