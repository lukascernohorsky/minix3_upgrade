#include <minix/driver.h>
#include <minix/com.h>
#include <acpi.h>
#include <assert.h>
#include <minix/acpi.h>

#include "acpi_globals.h"
#include "pci.h"
#include "pci_prt.h"

#define PCI_MAX_DEVICES PCI_PRT_DEVICES
#define PCI_MAX_PINS PCI_PRT_PINS

/* Native ACPICA output, not raw AML. Verify the common bounded reader's
 * byte layout against the actual platform headers on every target. */
_Static_assert(offsetof(ACPI_PCI_ROUTING_TABLE, Length) == PCI_PRT_LENGTH_OFFSET,
    "ACPICA PRT length offset");
_Static_assert(offsetof(ACPI_PCI_ROUTING_TABLE, Pin) == PCI_PRT_PIN_OFFSET,
    "ACPICA PRT pin offset");
_Static_assert(offsetof(ACPI_PCI_ROUTING_TABLE, Address) == PCI_PRT_ADDRESS_OFFSET,
    "ACPICA PRT address offset");
_Static_assert(offsetof(ACPI_PCI_ROUTING_TABLE, SourceIndex) == PCI_PRT_INDEX_OFFSET,
    "ACPICA PRT index offset");
_Static_assert(offsetof(ACPI_PCI_ROUTING_TABLE, Source) == PCI_PRT_SOURCE_OFFSET,
    "ACPICA PRT source offset");
_Static_assert(sizeof(ACPI_PCI_ROUTING_TABLE) == PCI_PRT_MIN_SIZE,
    "ACPICA PRT entry size");
_Static_assert(IRQ_ROUTE_LEVEL == 1 && IRQ_ROUTE_LOW == 2,
    "MINIX IRQ route mode flags");

struct pci_bridge {
	ACPI_HANDLE		handle;
	struct pci_prt_table	routes;
	int			primary_bus;
	int			secondary_bus;
	unsigned		device;
	struct pci_bridge 	* parent;
	struct pci_bridge	* children[PCI_MAX_DEVICES];
};

/* No PCI root has been discovered in PIC mode or on firmware with no
 * matching root. A zero-initialized bus number would expose IRQ 0. */
static struct pci_bridge pci_root_bridge = {
	.primary_bus = -1,
	.secondary_bus = -1
};

struct irq_resource {
	uint32_t		wanted;
	uint32_t		resource_index;
	uint32_t		gsi;
	unsigned		mode;
	bool			found;
};

static struct pci_bridge * find_bridge(struct pci_bridge * root,
					int pbnr,
					int dev,
					int sbnr)
{
	if (!root)
		return NULL;

	if (sbnr == -1) {
		if (root->secondary_bus == pbnr)
			return root->children[dev];
		else {
			/* serach all children */
			unsigned d;
			for (d = 0; d < PCI_MAX_DEVICES; d++) {
				struct pci_bridge * b;
				b = find_bridge(root->children[d],
						pbnr, dev, sbnr);
				if (b)
					return b;
			}
		}
	} else {
		if (root->secondary_bus == sbnr)
			return root;
		else {
			/* check all children */
			unsigned d;
			for (d = 0; d < PCI_MAX_DEVICES; d++) {
				struct pci_bridge * b;
				b = find_bridge(root->children[d],
						pbnr, dev, sbnr);
				if (b)
					return b;
			}
		}
	}

	return NULL;
}

void do_map_bridge(message *m)
{
	int err = OK;
	unsigned dev = ((struct acpi_map_bridge_req *)m)->device;
	unsigned pbnr = ((struct acpi_map_bridge_req *)m)->primary_bus;
	unsigned sbnr = ((struct acpi_map_bridge_req *)m)->secondary_bus;

	struct pci_bridge * bridge;

	if (dev >= PCI_MAX_DEVICES || pbnr > 255 || sbnr > 255) {
		err = EINVAL;
		goto map_error;
	}
	bridge = find_bridge(&pci_root_bridge, pbnr, dev, -1);

	if (!bridge) {
		err = ENODEV;
		goto map_error;
	}

	bridge->primary_bus = pbnr;
	bridge->secondary_bus = sbnr;

map_error:
	((struct acpi_map_bridge_resp *)m)->err = err;
}

#if 0
static ACPI_STATUS device_get_int(ACPI_HANDLE handle,
				char * name,
				ACPI_INTEGER * val)
{
	ACPI_STATUS status;
	char buff[sizeof(ACPI_OBJECT)];
	ACPI_BUFFER abuff;

	abuff.Length = sizeof(buff);
	abuff.Pointer = buff;

	status =  AcpiEvaluateObjectTyped(handle, name, NULL,
			&abuff, ACPI_TYPE_INTEGER);
	if (ACPI_SUCCESS(status)) {
		*val = ((ACPI_OBJECT *)abuff.Pointer)->Integer.Value;
	}

	return status;
}
#endif

void do_get_irq(message *m)
{
	struct pci_bridge * bridge;
	int irq;
	unsigned mode = 0;

	unsigned bus = ((struct acpi_get_irq_req *)m)->bus;
	unsigned dev = ((struct acpi_get_irq_req *)m)->dev;
	unsigned pin = ((struct acpi_get_irq_req *)m)->pin;

	bridge = NULL;
	if (bus <= 255 && dev < PCI_MAX_DEVICES && pin < PCI_MAX_PINS)
		bridge = find_bridge(&pci_root_bridge, -1, -1, bus);

	if (!bridge)
		irq = -1;
	else
		irq = pci_prt_table_get(&bridge->routes, dev, pin, &mode);

	((struct acpi_get_irq_resp *)m)->irq = irq;
	((struct acpi_get_irq_resp *)m)->mode = mode;
}

static int
route_mode(unsigned trigger, unsigned polarity)
{
	if ((trigger != ACPI_LEVEL_SENSITIVE && trigger != ACPI_EDGE_SENSITIVE) ||
	    (polarity != ACPI_ACTIVE_HIGH && polarity != ACPI_ACTIVE_LOW))
		return -1;
	return (trigger == ACPI_LEVEL_SENSITIVE ? IRQ_ROUTE_LEVEL : 0) |
	    (polarity == ACPI_ACTIVE_LOW ? IRQ_ROUTE_LOW : 0);
}

static ACPI_STATUS get_irq_resource(ACPI_RESOURCE *res, void *context)
{
	struct irq_resource * ires = (struct irq_resource *) context;
	int mode;

	/* _PRT SourceIndex selects a descriptor, not a member of its IRQ list. */
	if (ires->resource_index++ != ires->wanted)
		return AE_OK;

	if (res->Type == ACPI_RESOURCE_TYPE_IRQ) {
		ACPI_RESOURCE_IRQ *irq;

		irq = &res->Data.Irq;
		mode = route_mode(irq->Triggering, irq->Polarity);
		if (irq->InterruptCount != 1 || mode < 0)
			return AE_OK;
		ires->gsi = irq->Interrupts[0];
		ires->mode = (unsigned)mode;
		ires->found = true;
	} else if (res->Type == ACPI_RESOURCE_TYPE_EXTENDED_IRQ) {
		ACPI_RESOURCE_EXTENDED_IRQ *irq;

		irq = &res->Data.ExtendedIrq;
		mode = route_mode(irq->Triggering, irq->Polarity);
		if (irq->InterruptCount != 1 || mode < 0)
			return AE_OK;
		ires->gsi = irq->Interrupts[0];
		ires->mode = (unsigned)mode;
		ires->found = true;
	}

	return AE_OK;
}

static ACPI_STATUS get_pci_irq_routing(struct pci_bridge * bridge)
{
	ACPI_STATUS status;
	ACPI_BUFFER routes = { ACPI_ALLOCATE_BUFFER, NULL };
	ACPI_DEVICE_INFO *info = NULL;
	struct pci_prt_entry entry;
	size_t offset = 0;
	unsigned dev = 0, i;

	/* Named link paths and the terminating entry can put even the
	 * standard 128-entry QEMU root table above 4096 bytes. */
	status = AcpiGetIrqRoutingTable(bridge->handle, &routes);
	if (ACPI_FAILURE(status)) {
		if (status != AE_NOT_FOUND)
			printf("ACPI: failed to load PCI _PRT: %s\n",
			    AcpiFormatException(status));
		if (routes.Pointer != NULL)
			AcpiOsFree(routes.Pointer);
		/* Leave the existing PCI swizzle/firmware-line fallback available. */
		return bridge == &pci_root_bridge ? AE_OK : AE_NOT_FOUND;
	}

	/* Validate the whole allocated table before attaching a bridge or
	 * performing any firmware link lookups. A truncated row/terminator
	 * is not a partially successful routing table. */
	if (!pci_prt_validate(routes.Pointer, routes.Length)) {
		printf("ACPI: malformed PCI _PRT buffer\n");
		if (routes.Pointer != NULL)
			AcpiOsFree(routes.Pointer);
		return bridge == &pci_root_bridge ? AE_OK : AE_NOT_FOUND;
	}

	status = AcpiGetObjectInfo(bridge->handle, &info);
	if (ACPI_FAILURE(status) || info == NULL) {
		if (info != NULL)
			AcpiOsFree(info);
		AcpiOsFree(routes.Pointer);
		return ACPI_FAILURE(status) ? status : AE_BAD_DATA;
	}
	/* Validate the full address before conversion to the device key. */
	if (bridge != &pci_root_bridge &&
	    (!(info->Valid & ACPI_VALID_ADR) ||
	     !pci_prt_device(info->Address, &dev))) {
		AcpiOsFree(info);
		AcpiOsFree(routes.Pointer);
		return AE_NOT_FOUND;
	}
	bridge->device = bridge == &pci_root_bridge ? 0 : dev;
	AcpiOsFree(info);
	if (bridge != &pci_root_bridge) {
		bridge->parent->children[bridge->device] = bridge;
		bridge->primary_bus = bridge->secondary_bus = -1;
	}

	for (i = 0; i < PCI_MAX_DEVICES; i++)
		bridge->children[i] = NULL;

	while (pci_prt_next(routes.Pointer, routes.Length, &offset,
	    &entry) == PCI_PRT_ENTRY) {
		ACPI_HANDLE src_handle;
		char *source = (char *)routes.Pointer + entry.source_offset;
		struct irq_resource ires = { .wanted = 0 };
		bool recorded = false;

		if (!pci_prt_device(entry.address, &dev) ||
		    entry.pin >= PCI_MAX_PINS)
			continue;

		if (source[0] == '\0') {
			recorded = pci_prt_table_record(&bridge->routes, entry.address,
			    entry.pin, entry.source_index, IRQ_ROUTE_LEVEL | IRQ_ROUTE_LOW);
		} else {
			status = AcpiGetHandle(bridge->handle, source,
			    &src_handle);
			if (ACPI_SUCCESS(status)) {
				ires.wanted = entry.source_index;
				char crs[] = METHOD_NAME__CRS;

				status = AcpiWalkResources(src_handle, crs,
				    get_irq_resource, &ires);
				/* Do not publish a callback's candidate GSI if the
				 * resource walk itself failed after the callback. */
				if (ACPI_SUCCESS(status) && ires.found)
					recorded = pci_prt_table_record(&bridge->routes,
					    entry.address, entry.pin, ires.gsi, ires.mode);
				else if (ACPI_FAILURE(status))
					printf("ACPI: failed IRQ resource\n");
			} else
				printf("ACPI: failed AcpiGetHandle\n");
		}
		/* An explicit but unresolved/conflicting route cannot safely
		 * inherit a different function's route under the current ABI. */
		if (!recorded)
			pci_prt_table_unavailable(&bridge->routes, entry.address, entry.pin);
	}

	AcpiOsFree(routes.Pointer);
	return AE_OK;
}

static void bridge_init_irqtable(struct pci_bridge * bridge)
{
	pci_prt_table_init(&bridge->routes);
}

static ACPI_STATUS add_pci_dev(ACPI_HANDLE handle,
				UINT32 level,
				void *context,
				void **retval)
{
	ACPI_STATUS status;
	ACPI_HANDLE parent_handle;
	struct pci_bridge * bridge;
	struct pci_bridge * parent_bridge = (struct pci_bridge *) context;


	/* skip pci root when we get to it again */
	if (handle == pci_root_bridge.handle)
		return AE_OK;

	status = AcpiGetParent(handle, &parent_handle);
	if (!ACPI_SUCCESS(status))
		return status;
	/* skip devices that have a different parent */
	if (parent_handle != parent_bridge->handle)
		return AE_OK;

	bridge = malloc(sizeof(struct pci_bridge));
	if (!bridge)
		return AE_NO_MEMORY;
	bridge->handle = handle;
	bridge->parent = parent_bridge;
	bridge_init_irqtable(bridge);

	status =  get_pci_irq_routing(bridge);
	if (!(ACPI_SUCCESS(status))) {
		free(bridge);
		return status == AE_NOT_FOUND ? AE_OK : status;
	}

	/* get the pci bridges */
	status = AcpiGetDevices(NULL, add_pci_dev, bridge, NULL);
	return status;
}

static ACPI_STATUS add_pci_root_dev(ACPI_HANDLE handle,
				UINT32 level,
				void *context,
				void **retval)
{
	static unsigned called;
	ACPI_STATUS status;

	if (++called > 1) {
		printf("ACPI: Warning! Multi rooted PCI is not supported!\n");
		return AE_OK;
	}

	pci_root_bridge.handle = handle;
	pci_root_bridge.primary_bus = -1; /* undefined */
	pci_root_bridge.secondary_bus = 0; /* root bus is 0 in a single root
					      system */
	bridge_init_irqtable(&pci_root_bridge);

	status = get_pci_irq_routing(&pci_root_bridge);
	if (!ACPI_SUCCESS(status))
		return status;

	/* get the pci bridges */
	status = AcpiGetDevices(NULL, add_pci_dev, &pci_root_bridge, NULL);
	return status;
}

ACPI_STATUS pci_scan_devices(void)
{
	ACPI_STATUS status;
	char root_hid[] = "PNP0A03";

	/* do not scan devices in PIC mode */
	if (!machine.apic_enabled)
		return AE_OK;

	/* get the root first */
	status = AcpiGetDevices(root_hid, add_pci_root_dev, NULL, NULL);
	return status;
}
