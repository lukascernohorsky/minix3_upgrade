/*
 * Bounded consumer of ACPICA's native PCI interrupt-routing table and
 * the existing MINIX function-independent route key. No AML evaluation,
 * PCI configuration access or interrupt-controller operations.
 */
#include "pci_prt.h"

#include <string.h>

#define ROUTE_UNSET (-1)
#define ROUTE_UNAVAILABLE (-2)

enum pci_prt_result
pci_prt_next(const void *buffer, size_t size, size_t *offset,
    struct pci_prt_entry *out)
{
	const unsigned char *p;
	struct pci_prt_entry entry;
	size_t left, i;
	uint32_t length;

	if (!buffer || !offset || !out || *offset > size ||
	    (*offset & 7U) || size - *offset < PCI_PRT_MIN_SIZE)
		return PCI_PRT_BAD;

	left = size - *offset;
	p = (const unsigned char *)buffer + *offset;
	memcpy(&length, p + PCI_PRT_LENGTH_OFFSET, sizeof(length));
	if (!length) {
		/* ACPICA allocates and clears a complete extra record. Any
		 * unused buffer tail must remain zero; never read another row
		 * after the terminating record. */
		for (i = 0; i < left; i++)
			if (p[i] != 0)
				return PCI_PRT_BAD;
		return PCI_PRT_END;
	}
	if (length < PCI_PRT_MIN_SIZE || length > left || (length & 7U))
		return PCI_PRT_BAD;
	if (!memchr(p + PCI_PRT_SOURCE_OFFSET, '\0',
	    length - PCI_PRT_SOURCE_OFFSET))
		return PCI_PRT_BAD;

	/* Copy native integer fields to avoid unaligned/aliased accesses
	 * and do not narrow 64-bit addresses before validation. */
	memcpy(&entry.address, p + PCI_PRT_ADDRESS_OFFSET,
	    sizeof(entry.address));
	memcpy(&entry.pin, p + PCI_PRT_PIN_OFFSET, sizeof(entry.pin));
	memcpy(&entry.source_index, p + PCI_PRT_INDEX_OFFSET,
	    sizeof(entry.source_index));
	entry.source_offset = *offset + PCI_PRT_SOURCE_OFFSET;
	*out = entry;
	*offset += length; /* length <= size - *offset */
	return PCI_PRT_ENTRY;
}

bool
pci_prt_validate(const void *buffer, size_t size)
{
	struct pci_prt_entry entry;
	size_t offset = 0;
	enum pci_prt_result result;

	if (size & 7U)
		return false;
	do {
		result = pci_prt_next(buffer, size, &offset, &entry);
	} while (result == PCI_PRT_ENTRY);
	return result == PCI_PRT_END;
}

bool
pci_prt_device(uint64_t address, unsigned *device)
{
	uint64_t dev = address >> 16;
	unsigned function = (unsigned)(address & 0xffffU);

	if (!device || dev >= PCI_PRT_DEVICES ||
	    (function > 7 && function != 0xffffU))
		return false;
	*device = (unsigned)dev;
	return true;
}

void
pci_prt_table_init(struct pci_prt_table *table)
{
	unsigned i;

	for (i = 0; i < PCI_PRT_SLOTS; i++) {
		table->slots[i].irq = ROUTE_UNSET;
		table->slots[i].mode = 0;
	}
}

static struct pci_prt_route *
route_slot(struct pci_prt_table *table, uint64_t address, unsigned pin)
{
	unsigned dev;

	if (!table || !pci_prt_device(address, &dev) || pin >= PCI_PRT_PINS)
		return NULL;
	return &table->slots[dev * PCI_PRT_PINS + pin];
}

bool
pci_prt_table_record(struct pci_prt_table *table, uint64_t address,
    unsigned pin, uint32_t gsi, unsigned mode)
{
	struct pci_prt_route *slot = route_slot(table, address, pin);

	/* PCI interrupt line 255 is unknown, and the current mode is a
	 * two-bit polarity/trigger pair. Invalid inputs are not routes. */
	if (!slot || gsi >= 255U || mode > 3U)
		return false;
	if (slot->irq == ROUTE_UNSET) {
		slot->irq = (int)gsi;
		slot->mode = mode;
		return true;
	}
	if (slot->irq == (int)gsi && slot->mode == mode)
		return true;

	/* A different route for the same key cannot be represented in the
	 * function-independent IPC ABI. Do not select the last row. */
	slot->irq = ROUTE_UNAVAILABLE;
	slot->mode = 0;
	return false;
}

void
pci_prt_table_unavailable(struct pci_prt_table *table, uint64_t address,
    unsigned pin)
{
	struct pci_prt_route *slot = route_slot(table, address, pin);

	if (slot) {
		slot->irq = ROUTE_UNAVAILABLE;
		slot->mode = 0;
	}
}

int
pci_prt_table_get(const struct pci_prt_table *table, unsigned dev,
    unsigned pin, unsigned *mode)
{
	const struct pci_prt_route *slot;

	if (mode)
		*mode = 0;
	if (!table || dev >= PCI_PRT_DEVICES || pin >= PCI_PRT_PINS)
		return -1;
	slot = &table->slots[dev * PCI_PRT_PINS + pin];
	if (slot->irq < 0)
		return -1;
	if (mode)
		*mode = slot->mode;
	return slot->irq;
}
