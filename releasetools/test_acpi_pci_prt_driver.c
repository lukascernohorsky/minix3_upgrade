/*
 * Compile the actual ACPI PCI driver with its actual ACPICA host public
 * headers and MINIX ACPI IPC structs. Only the OS and firmware calls are
 * inert fixtures; no firmware interpreter, PCI port or IRQ is accessed.
 */
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "pci_prt.h"
#include "pci.c"

struct machine machine;
static unsigned char payload[8192];
static size_t payload_size;
static unsigned outstanding, handles, walks, object_queries;
static ACPI_STATUS table_status, info_status, walk_status, handle_status;
static UINT64 device_address;
static UINT32 device_valid;
static unsigned irq_count, irq_trigger, irq_polarity, irq_gsi, irq_type;
static int allocate_on_error;

static void reset_fixture(void)
{
	assert(outstanding == 0);
	memset(&pci_root_bridge, 0, sizeof(pci_root_bridge));
	pci_root_bridge.secondary_bus = 0;
	bridge_init_irqtable(&pci_root_bridge);
	memset(payload, 0, sizeof(payload));
	payload_size = 0;
	handles = walks = object_queries = 0;
	table_status = info_status = walk_status = handle_status = AE_OK;
	device_address = 0;
	device_valid = ACPI_VALID_ADR;
	irq_count = 1;
	irq_trigger = ACPI_LEVEL_SENSITIVE;
	irq_polarity = ACPI_ACTIVE_HIGH;
	irq_gsi = 16;
	irq_type = ACPI_RESOURCE_TYPE_EXTENDED_IRQ;
	allocate_on_error = 0;
}

static void
append_entry(UINT64 addr, UINT32 pin, UINT32 index, const char *name)
{
	size_t length = (offsetof(ACPI_PCI_ROUTING_TABLE, Source) +
	    strlen(name) + 1 + 7) & ~(size_t)7;
	ACPI_PCI_ROUTING_TABLE row;

	assert(length <= sizeof(payload) - payload_size - sizeof(row));
	memset(&row, 0, sizeof(row));
	row.Length = (UINT32)length;
	row.Pin = pin;
	row.Address = addr;
	row.SourceIndex = index;
	memcpy(payload + payload_size, &row, offsetof(ACPI_PCI_ROUTING_TABLE, Source));
	memcpy(payload + payload_size + offsetof(ACPI_PCI_ROUTING_TABLE, Source),
	    name, strlen(name) + 1);
	payload_size += length;
}

static void
terminate_table(void)
{
	payload_size += sizeof(ACPI_PCI_ROUTING_TABLE);
	assert(payload_size <= sizeof(payload));
}

void AcpiOsFree(void *p)
{
	assert(p && outstanding);
	outstanding--;
	free(p);
}

const char *AcpiFormatException(ACPI_STATUS s)
{
	(void)s;
	return "fixture error";
}

ACPI_STATUS AcpiGetIrqRoutingTable(ACPI_HANDLE h, ACPI_BUFFER *out)
{
	(void)h;
	assert(out->Length == ACPI_ALLOCATE_BUFFER && out->Pointer == NULL);
	if (table_status != AE_OK && !allocate_on_error)
		return table_status;
	out->Pointer = malloc(payload_size);
	assert(out->Pointer);
	memcpy(out->Pointer, payload, payload_size);
	out->Length = payload_size;
	outstanding++;
	return table_status;
}

ACPI_STATUS AcpiGetObjectInfo(ACPI_HANDLE h, ACPI_DEVICE_INFO **i)
{
	(void)h;
	object_queries++;
	if (info_status != AE_OK && !allocate_on_error)
		return info_status;
	*i = calloc(1, sizeof(**i));
	assert(*i);
	(*i)->Address = device_address;
	(*i)->Valid = device_valid;
	outstanding++;
	return info_status;
}

ACPI_STATUS AcpiGetHandle(ACPI_HANDLE h, ACPI_STRING name, ACPI_HANDLE *out)
{
	(void)h;
	assert(strcmp(name, "\\_SB_.GSIA") == 0);
	handles++;
	*out = NULL;
	return handle_status;
}

ACPI_STATUS AcpiWalkResources(ACPI_HANDLE h, char *method,
    ACPI_WALK_RESOURCE_CALLBACK fn, void *ctx)
{
	ACPI_RESOURCE io, irq;

	(void)h;
	assert(strcmp(method, "_CRS") == 0);
	walks++;
	memset(&io, 0, sizeof(io));
	io.Type = ACPI_RESOURCE_TYPE_IO;
	memset(&irq, 0, sizeof(irq));
	irq.Type = irq_type;
	if (irq_type == ACPI_RESOURCE_TYPE_IRQ) {
		irq.Data.Irq.InterruptCount = irq_count;
		irq.Data.Irq.Triggering = irq_trigger;
		irq.Data.Irq.Polarity = irq_polarity;
		irq.Data.Irq.Interrupts[0] = irq_gsi;
	} else {
		irq.Data.ExtendedIrq.InterruptCount = irq_count;
		irq.Data.ExtendedIrq.Triggering = irq_trigger;
		irq.Data.ExtendedIrq.Polarity = irq_polarity;
		irq.Data.ExtendedIrq.Interrupts[0] = irq_gsi;
	}
	assert(fn(&io, ctx) == AE_OK);
	assert(fn(&irq, ctx) == AE_OK);
	return walk_status;
}

ACPI_STATUS AcpiGetParent(ACPI_HANDLE h, ACPI_HANDLE *out)
{
	(void)h; (void)out;
	abort(); /* not exercised by these direct routing/IPC fixtures */
}

ACPI_STATUS AcpiGetDevices(char *hid, ACPI_WALK_CALLBACK fn, void *ctx,
    void **ret)
{
	(void)fn; (void)ctx; (void)ret;
	/* A scan that finds no PNP0A03 root is a valid ACPICA outcome. */
	assert(hid && strcmp(hid, "PNP0A03") == 0);
	return AE_OK;
}

static int
root_irq(unsigned dev, unsigned pin, unsigned *mode)
{
	message m;
	memset(&m, 0, sizeof(m));
	((struct acpi_get_irq_req *)&m)->dev = dev;
	((struct acpi_get_irq_req *)&m)->pin = pin;
	do_get_irq(&m);
	*mode = ((struct acpi_get_irq_resp *)&m)->mode;
	return ((struct acpi_get_irq_resp *)&m)->irq;
}

int main(void)
{
	unsigned i, mode;
	struct pci_bridge child;
	message m;

	/* Exercise the actual static initial state before any fixture reset. */
	machine.apic_enabled = 0;
	assert(pci_scan_devices() == AE_OK);
	assert(root_irq(0, 0, &mode) == -1 && mode == 0);
	machine.apic_enabled = 1;
	assert(pci_scan_devices() == AE_OK);
	assert(root_irq(0, 0, &mode) == -1 && mode == 0);
	puts("PASS: PIC or no discovered PCI root never advertises IRQ zero");

	reset_fixture();
	for (i = 0; i < PCI_PRT_SLOTS; i++)
		append_entry((UINT64)(i / PCI_PRT_PINS) << 16,
		    i % PCI_PRT_PINS, 1, "\\_SB_.GSIA");
	terminate_table();
	assert(payload_size == 4120);
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	for (i = 0; i < PCI_PRT_SLOTS; i++)
		assert(root_irq(i / PCI_PRT_PINS, i % PCI_PRT_PINS, &mode) == 16 &&
		    mode == IRQ_ROUTE_LEVEL);
	assert(handles == 128 && walks == 128 && outstanding == 0);
	assert(route_mode(ACPI_EDGE_SENSITIVE, ACPI_ACTIVE_LOW) == IRQ_ROUTE_LOW);
	assert(route_mode(5, ACPI_ACTIVE_LOW) == -1);
	puts("PASS: actual driver reads 128 named routes in 4120 bytes, selects source descriptor");

	/* All invalid address/pin rows must be rejected before lookup.
	 * In particular, a high address must not narrow to device zero. */
	reset_fixture();
	append_entry(0xffff, 0, 17, "");
	append_entry(UINT64_C(1) << 48, 0, 1, "\\_SB_.GSIA");
	append_entry(UINT64_C(32) << 16, 0, 1, "\\_SB_.GSIA");
	append_entry(8, 0, 1, "\\_SB_.GSIA");
	append_entry(0, 4, 1, "\\_SB_.GSIA");
	append_entry(0, 1, 255, "");
	terminate_table();
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(root_irq(0, 0, &mode) == 17 && mode == (IRQ_ROUTE_LEVEL | IRQ_ROUTE_LOW));
	assert(root_irq(0, 1, &mode) == -1 && mode == 0);
	assert(handles == 0 && walks == 0 && outstanding == 0);
	puts("PASS: actual driver retains direct route, rejects invalid high address/pin/GSI");

	reset_fixture();
	append_entry(0, 0, 16, "");
	append_entry(1, 0, 17, "");
	append_entry(0xffff, 0, 16, "");
	append_entry(0, 1, 18, "");
	append_entry(1, 1, 18, "");
	terminate_table();
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(root_irq(0, 0, &mode) == -1 && mode == 0);
	assert(root_irq(0, 1, &mode) == 18 && mode == (IRQ_ROUTE_LEVEL | IRQ_ROUTE_LOW));
	puts("PASS: actual driver does not choose last conflicting function route");

	reset_fixture();
	append_entry(0, 0, 1, "\\_SB_.GSIA");
	terminate_table();
	walk_status = AE_ERROR; /* callback supplies GSI before producer fails */
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(root_irq(0, 0, &mode) == -1 && mode == 0);
	assert(walks == 1 && outstanding == 0);
	reset_fixture();
	append_entry(0, 0, 19, "");
	append_entry(1, 0, 1, "\\_SB_.GSIA");
	walk_status = AE_ERROR;
	append_entry(0xffff, 0, 19, "");
	terminate_table();
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(root_irq(0, 0, &mode) == -1 && mode == 0);
	puts("PASS: failed resource walk publishes no route, unresolved duplicate stays unavailable");

	reset_fixture();
	append_entry(0, 0, 1, "\\_SB_.GSIA");
	terminate_table();
	handle_status = AE_NOT_FOUND;
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(root_irq(0, 0, &mode) == -1 && mode == 0);
	assert(handles == 1 && walks == 0 && outstanding == 0);
	reset_fixture();
	append_entry(0, 0, 1, "\\_SB_.GSIA");
	terminate_table();
	irq_trigger = 5;
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(root_irq(0, 0, &mode) == -1 && mode == 0);
	puts("PASS: missing link and invalid trigger produce no published route");

	reset_fixture();
	append_entry(0, 0, 1, "\\_SB_.GSIA");
	terminate_table();
	irq_type = ACPI_RESOURCE_TYPE_IRQ;
	irq_count = 2;
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(root_irq(0, 0, &mode) == -1 && mode == 0);
	reset_fixture();
	append_entry(0, 0, 1, "\\_SB_.GSIA");
	terminate_table();
	irq_type = ACPI_RESOURCE_TYPE_IRQ;
	irq_gsi = 9;
	irq_polarity = ACPI_ACTIVE_LOW;
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(root_irq(0, 0, &mode) == 9 && mode == (IRQ_ROUTE_LEVEL | IRQ_ROUTE_LOW));
	reset_fixture();
	append_entry(0, 0, 0, "\\_SB_.GSIA"); /* selected non-IRQ descriptor */
	terminate_table();
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(root_irq(0, 0, &mode) == -1 && mode == 0);
	puts("PASS: legacy IRQ, multiple IRQ and non-IRQ source-index semantics");

	reset_fixture();
	append_entry(0, 0, 1, "\\_SB_.GSIA");
	append_entry(0, 1, 19, "");
	terminate_table();
	payload_size--; /* missing full terminator after valid rows */
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(root_irq(0, 0, &mode) == -1 && root_irq(0, 1, &mode) == -1);
	assert(handles == 0 && object_queries == 0 && outstanding == 0);
	memset(&child, 0, sizeof(child));
	child.parent = &pci_root_bridge;
	bridge_init_irqtable(&child);
	assert(get_pci_irq_routing(&child) == AE_NOT_FOUND);
	assert(pci_root_bridge.children[0] == NULL && outstanding == 0);
	puts("PASS: malformed table rejected before link lookup or child attachment");

	reset_fixture();
	terminate_table();
	table_status = AE_NOT_FOUND;
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(get_pci_irq_routing(&child) == AE_NOT_FOUND);
	table_status = AE_ERROR;
	allocate_on_error = 1;
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_OK);
	assert(get_pci_irq_routing(&child) == AE_NOT_FOUND);
	assert(outstanding == 0);
	table_status = AE_OK;
	info_status = AE_ERROR;
	assert(get_pci_irq_routing(&pci_root_bridge) == AE_ERROR);
	assert(outstanding == 0);
	puts("PASS: route/object lookup failures release allocated buffers");

	reset_fixture();
	append_entry(0, 0, 1, "\\_SB_.GSIA");
	terminate_table();
	memset(&child, 0, sizeof(child));
	child.parent = &pci_root_bridge;
	bridge_init_irqtable(&child);
	device_valid = 0;
	assert(get_pci_irq_routing(&child) == AE_NOT_FOUND);
	device_valid = ACPI_VALID_ADR;
	device_address = UINT64_C(32) << 16;
	assert(get_pci_irq_routing(&child) == AE_NOT_FOUND);
	device_address = UINT64_C(1) << 48;
	assert(get_pci_irq_routing(&child) == AE_NOT_FOUND);
	assert(pci_root_bridge.children[0] == NULL && outstanding == 0);
	device_address = UINT64_C(3) << 16;
	assert(get_pci_irq_routing(&child) == AE_OK);
	assert(pci_root_bridge.children[3] == &child && outstanding == 0);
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
	assert(root_irq(0, 4, &mode) == -1 && mode == 0);
	assert(root_irq(32, 0, &mode) == -1 && mode == 0);
	puts("PASS: actual bridge address validation, bus mapping and IRQ IPC bounds");

	return 0;
}
