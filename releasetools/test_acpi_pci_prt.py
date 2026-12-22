#!/usr/bin/env python3
"""Exercise the actual ACPI PCI table reader with an ACPICA-shaped host fixture."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile


root = Path(__file__).resolve().parents[1] / "minix/drivers/power/acpi"
pci = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "pci.c"
reader = re.search(
    r"^static ACPI_STATUS get_pci_irq_routing\(.*?^}", pci.read_text(), re.M | re.S
).group()
helpers = re.search(
    r"^static void add_irq\(.*?(?=^static ACPI_STATUS get_pci_irq_routing)",
    pci.read_text(), re.M | re.S,
).group()
ipc_header = (root.parents[2] / "include/minix/acpi.h").read_text()
ipc_layout = "\n".join(re.findall(
    r"^struct acpi_(?:request_hdr|get_irq_req|get_irq_resp|map_bridge_req|map_bridge_resp) \{.*?^};",
    ipc_header, re.M | re.S))
lookup = "\n".join(re.search(pattern, pci.read_text(), re.M | re.S).group()
    for pattern in (r"^static struct pci_bridge \* find_bridge\(.*?^}",
                    r"^void do_map_bridge\(.*?^}",
                    r"^void do_get_irq\(.*?^}"))
table_layout = re.search(
    r"^typedef struct acpi_pci_routing_table\b.*?} ACPI_PCI_ROUTING_TABLE;",
    (root / "include/acrestyp.h").read_text(), re.M | re.S
).group()
c = r"""
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef uint32_t UINT32;
typedef uint64_t UINT64;
typedef int ACPI_STATUS;
typedef void *ACPI_HANDLE;
typedef struct { size_t Length; void *Pointer; } ACPI_BUFFER;
typedef struct { UINT64 Address; unsigned Valid; } ACPI_DEVICE_INFO;
#define ACPI_VALID_ADR 2
#define OK 0
typedef int32_t endpoint_t;
typedef int32_t i32_t;
typedef uint32_t u32_t;
typedef struct { uint32_t words[16]; } message;
#define AE_OK 0
#define AE_NOT_FOUND 1
#define AE_BUFFER_OVERFLOW 2
#define AE_ERROR 3
#define ACPI_FAILURE(s) ((s) != AE_OK)
#define ACPI_ALLOCATE_BUFFER ((size_t)-1)
#define METHOD_NAME__CRS "_CRS"
#define PCI_MAX_DEVICES 32
#define PCI_MAX_PINS 4
#define IRQ_ROUTE_LEVEL 1
#define IRQ_ROUTE_LOW 2
#define ACPI_LEVEL_SENSITIVE 0
#define ACPI_EDGE_SENSITIVE 1
#define ACPI_ACTIVE_HIGH 0
#define ACPI_ACTIVE_LOW 1
#define ACPI_RESOURCE_TYPE_IRQ 1
#define ACPI_RESOURCE_TYPE_EXTENDED_IRQ 2
typedef struct { unsigned InterruptCount, Triggering, Polarity; unsigned Interrupts[2]; } ACPI_RESOURCE_IRQ;
typedef ACPI_RESOURCE_IRQ ACPI_RESOURCE_EXTENDED_IRQ;
typedef struct { unsigned Type; union { ACPI_RESOURCE_IRQ Irq; ACPI_RESOURCE_EXTENDED_IRQ ExtendedIrq; } Data; } ACPI_RESOURCE;
typedef unsigned char u8_t;
""" + table_layout + ipc_layout + r"""
struct pci_bridge {
    ACPI_HANDLE handle;
    unsigned device;
    int primary_bus, secondary_bus;
    struct pci_bridge *parent, *children[PCI_MAX_DEVICES];
    int irqtable[PCI_MAX_DEVICES * PCI_MAX_PINS];
    unsigned irqmode[PCI_MAX_DEVICES * PCI_MAX_PINS];
};
struct irq_resource { struct pci_bridge *bridge; ACPI_PCI_ROUTING_TABLE *tbl; UINT32 resource_index; };
static struct pci_bridge pci_root_bridge;
static int table_status, fail_info;
static UINT64 device_address;
static unsigned device_valid = ACPI_VALID_ADR;
static unsigned outstanding;
static void AcpiOsFree(void *p) {
    assert(p && outstanding);
    outstanding--;
    free(p);
}
static const char *AcpiFormatException(ACPI_STATUS s) {
    return s == AE_BUFFER_OVERFLOW ? "AE_BUFFER_OVERFLOW" : "AE_ERROR";
}
static ACPI_STATUS AcpiGetIrqRoutingTable(ACPI_HANDLE h, ACPI_BUFFER *out) {
    (void)h;
    if (table_status == AE_NOT_FOUND) return AE_NOT_FOUND;
    const char name[] = "\\_SB_.GSIA";
    const size_t entry = (sizeof(ACPI_PCI_ROUTING_TABLE) - 4 + sizeof(name) + 7) & ~(size_t)7;
    const unsigned count = PCI_MAX_DEVICES * PCI_MAX_PINS;
    const size_t bytes = count * entry + sizeof(ACPI_PCI_ROUTING_TABLE);
    assert(bytes == 4120);
    if (out->Length == ACPI_ALLOCATE_BUFFER) {
        assert(out->Pointer == NULL);
        out->Pointer = calloc(1, bytes);
        assert(out->Pointer);
        outstanding++;
    } else if (out->Length < bytes) {
        out->Length = bytes;
        return AE_BUFFER_OVERFLOW;
    }
    out->Length = bytes;
    if (table_status != AE_OK) return table_status;
    for (unsigned i = 0; i < count; i++) {
        ACPI_PCI_ROUTING_TABLE *t = (void *)((char *)out->Pointer + entry * i);
        t->Length = entry;
        t->Address = (UINT64)(i / PCI_MAX_PINS) << 16;
        t->Pin = i % PCI_MAX_PINS;
        t->SourceIndex = 1;
        memcpy((char *)t + offsetof(ACPI_PCI_ROUTING_TABLE, Source), name, sizeof(name));
    }
    return AE_OK;
}
static ACPI_STATUS AcpiGetObjectInfo(ACPI_HANDLE h, ACPI_DEVICE_INFO **i) {
    (void)h;
    if (fail_info) return AE_ERROR;
    *i = calloc(1, sizeof(**i));
    assert(*i);
    (*i)->Address = device_address;
    (*i)->Valid = device_valid;
    outstanding++;
    return AE_OK;
}
""" + helpers + r"""
static ACPI_STATUS AcpiGetHandle(ACPI_HANDLE h, const char *name, ACPI_HANDLE *out) {
    (void)h;
    assert(strcmp(name, "\\_SB_.GSIA") == 0);
    *out = NULL;
    return AE_OK;
}
static ACPI_STATUS AcpiWalkResources(ACPI_HANDLE h, const char *method,
                                ACPI_STATUS (*fn)(ACPI_RESOURCE *, void *), void *ctx) {
    (void)h;
    assert(strcmp(method, "_CRS") == 0);
    ACPI_RESOURCE io = {0};
    ACPI_RESOURCE irq = {.Type = ACPI_RESOURCE_TYPE_EXTENDED_IRQ,
                         .Data.ExtendedIrq = {1, ACPI_LEVEL_SENSITIVE, ACPI_ACTIVE_HIGH, {16, 77}}};
    assert(fn(&io, ctx) == AE_OK);
    return fn(&irq, ctx);
}
""" + reader + lookup + r"""
int main(void) {
    assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
    for (unsigned i = 0; i < PCI_MAX_DEVICES * PCI_MAX_PINS; i++)
        if (pci_root_bridge.irqtable[i] != 16) {
            fprintf(stderr, "expected GSI 16 for 128 table entries (missing at %u)\n", i);
            return 1;
        }
    assert(outstanding == 0);
    assert(pci_root_bridge.irqmode[0] == IRQ_ROUTE_LEVEL);
    assert(route_mode(ACPI_EDGE_SENSITIVE, ACPI_ACTIVE_LOW) == IRQ_ROUTE_LOW);
    assert(route_mode(5, ACPI_ACTIVE_LOW) == -1);
    add_irq(&pci_root_bridge, 0, 0, 256, 0);
    assert(pci_root_bridge.irqtable[0] == 16);
    ACPI_PCI_ROUTING_TABLE t = {.SourceIndex = 1};
    struct irq_resource r = {&pci_root_bridge, &t, 0};
    ACPI_RESOURCE irq = {.Type = ACPI_RESOURCE_TYPE_IRQ,
                         .Data.Irq = {2, ACPI_LEVEL_SENSITIVE, ACPI_ACTIVE_LOW, {9, 10}}};
    assert(get_irq_resource(&irq, &r) == AE_OK);
    assert(get_irq_resource(&irq, &r) == AE_OK);
    assert(pci_root_bridge.irqtable[0] == 16);
    table_status = AE_NOT_FOUND;
    assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
    assert(outstanding == 0);
    table_status = AE_ERROR;
    assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
    assert(outstanding == 0);
    table_status = AE_OK;
    fail_info = 1;
    assert(get_pci_irq_routing(&pci_root_bridge) == AE_ERROR);
    assert(outstanding == 0);
    fail_info = 0;
    struct pci_bridge child = {.parent = &pci_root_bridge};
    table_status = AE_NOT_FOUND;
    assert(get_pci_irq_routing(&child) == AE_NOT_FOUND);
    assert(outstanding == 0);
    table_status = AE_OK;
    device_valid = 0;
    assert(get_pci_irq_routing(&child) == AE_NOT_FOUND);
    assert(pci_root_bridge.children[0] == NULL && outstanding == 0);
    device_valid = ACPI_VALID_ADR;
    device_address = (UINT64)32 << 16;
    assert(get_pci_irq_routing(&child) == AE_NOT_FOUND);
    assert(outstanding == 0);
    device_address = (UINT64)3 << 16;
    assert(get_pci_irq_routing(&child) == AE_OK);
    assert(pci_root_bridge.children[3] == &child && outstanding == 0);
    message m;
    memset(&m, 0, sizeof(m));
    ((struct acpi_map_bridge_req *)&m)->device = 32;
    do_map_bridge(&m);
    assert(((struct acpi_map_bridge_resp *)&m)->err == EINVAL);
    memset(&m, 0, sizeof(m));
    ((struct acpi_map_bridge_req *)&m)->device = 3;
    ((struct acpi_map_bridge_req *)&m)->secondary_bus = 2;
    do_map_bridge(&m);
    assert(((struct acpi_map_bridge_resp *)&m)->err == OK);
    memset(&m, 0, sizeof(m));
    ((struct acpi_get_irq_req *)&m)->bus = 2;
    do_get_irq(&m);
    assert(((struct acpi_get_irq_resp *)&m)->irq == 16);
    assert(((struct acpi_get_irq_resp *)&m)->mode == IRQ_ROUTE_LEVEL);
    memset(&m, 0, sizeof(m));
    ((struct acpi_get_irq_req *)&m)->pin = 4;
    do_get_irq(&m);
    assert(((struct acpi_get_irq_resp *)&m)->irq == -1);
    assert(((struct acpi_get_irq_resp *)&m)->mode == 0);
    puts("ACPI PCI: all 128 routes, buffer cleanup and bridge bounds passed");
    return 0;
}
"""
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    (work / "test.c").write_text("#include <stddef.h>\n" + c)
    subprocess.run(["cc", "-std=c99", "-Wall", "-Wextra", "-Werror",
                    "-Wno-unused-function", str(work / "test.c"), "-o", str(work / "test")],
                   check=True)
    subprocess.run([str(work / "test")], check=True)
