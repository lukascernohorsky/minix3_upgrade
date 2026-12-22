#!/usr/bin/env python3
"""Exercise the IOAPIC route computation used by the kernel."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/arch/i386/apic.c").read_text()
routes = src[src.index("static unsigned\nioapic_irq_mode("):
             src.index("void ioapic_set_irq(")]
cfg = (root / "etc/system.conf").read_text()
services = re.findall(r"^service\s+(\S+)\s*\{(.*?)^};", cfg, re.M | re.S)
assert [n for n, body in services if re.search(r"\bIRQROUTE\b", body)] == ["pci"]

fixture = r"""
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stddef.h>
#define NR_IRQ_VECTORS 64
#define IRQ_ROUTE_VALID 0x80
#define IRQ_ROUTE_LEVEL 1
#define IRQ_ROUTE_LOW 2
#define APIC_ICR_TRIGGER (1u << 15)
#define APIC_ICR_INT_POLARITY (1u << 13)
#define OK 0
typedef uint32_t u32_t;
typedef void (*eoi_method_t)(void);
static void ioapic_eoi_edge(void) {}
static void ioapic_eoi_level(void) {}
static struct { unsigned gsi_base, pins; } io_apic[] = {{0, 24}, {32, 24}};
static unsigned nioapics = 2;
static struct { void *ioa; unsigned vector; } io_apic_irq[64];
static unsigned char irq_route[64];
""" + routes + r"""
int main(void)
{
    u32_t low;
    io_apic_irq[10].vector = 42;
    set_irq_redir_low(10, &low);
    assert(low == 42 && set_eoi_method(10) == ioapic_eoi_edge);
    io_apic_irq[10].ioa = &io_apic[0];
    assert(ioapic_configure_irq(10, IRQ_ROUTE_LEVEL) == EBUSY);
    io_apic_irq[10].ioa = NULL;
    assert(ioapic_configure_irq(10, IRQ_ROUTE_LEVEL) == OK);
    set_irq_redir_low(10, &low);
    assert(low == (42 | APIC_ICR_TRIGGER));
    assert(set_eoi_method(10) == ioapic_eoi_level);
    io_apic_irq[10].ioa = &io_apic[0];
    assert(ioapic_configure_irq(10, IRQ_ROUTE_LEVEL) == OK);
    assert(ioapic_configure_irq(10, IRQ_ROUTE_LEVEL | IRQ_ROUTE_LOW) == EBUSY);
    io_apic_irq[10].ioa = NULL;
    assert(ioapic_configure_irq(10, 0) == EBUSY);
    assert(ioapic_configure_irq(25, 0) == ENXIO);
    assert(ioapic_configure_irq(33, IRQ_ROUTE_LOW) == OK);
    set_irq_redir_low(33, &low);
    assert(low == APIC_ICR_INT_POLARITY);
    assert(set_eoi_method(33) == ioapic_eoi_edge);
    assert(ioapic_configure_irq(64, 0) == EINVAL);
    assert(ioapic_configure_irq(19, 8) == EINVAL);
    set_irq_redir_low(19, &low);
    assert(low == (APIC_ICR_TRIGGER | APIC_ICR_INT_POLARITY));
    return 0;
}
"""
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    (work / "test.c").write_text(fixture)
    subprocess.run(["cc", "-std=c99", "-Wall", "-Wextra", "-Werror",
                    str(work / "test.c"), "-o", str(work / "test")], check=True)
    subprocess.run([str(work / "test")], check=True)
print("IOAPIC PCI route polarity, trigger and conflicts passed")
