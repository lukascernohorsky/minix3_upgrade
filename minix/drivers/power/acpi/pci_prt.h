#ifndef _DRIVERS_ACPI_PCI_PRT_H
#define _DRIVERS_ACPI_PCI_PRT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define PCI_PRT_DEVICES 32U
#define PCI_PRT_PINS 4U
#define PCI_PRT_SLOTS (PCI_PRT_DEVICES * PCI_PRT_PINS)

/* Native-memory layout returned by ACPICA AcpiGetIrqRoutingTable,
 * not a firmware wire layout. pci.c checks all offsets against the
 * actual ACPICA definition on each target data model. */
#define PCI_PRT_LENGTH_OFFSET 0U
#define PCI_PRT_PIN_OFFSET 4U
#define PCI_PRT_ADDRESS_OFFSET 8U
#define PCI_PRT_INDEX_OFFSET 16U
#define PCI_PRT_SOURCE_OFFSET 20U
#define PCI_PRT_MIN_SIZE 24U

enum pci_prt_result {
	PCI_PRT_BAD = -1,
	PCI_PRT_END,
	PCI_PRT_ENTRY
};

struct pci_prt_entry {
	uint64_t address;
	uint32_t pin;
	uint32_t source_index;
	size_t source_offset;
};

struct pci_prt_route {
	int irq;
	unsigned mode;
};
struct pci_prt_table {
	struct pci_prt_route slots[PCI_PRT_SLOTS];
};

/* Advance only on a complete bounded row; leave output and cursor
 * unchanged on end or invalid input. */
enum pci_prt_result pci_prt_next(const void *, size_t, size_t *,
    struct pci_prt_entry *);
bool pci_prt_validate(const void *, size_t);

/* The current MINIX ACPI IPC route key is device/pin, not function.
 * Validate the *full* address and preserve the function-independent key. */
bool pci_prt_device(uint64_t, unsigned *);
void pci_prt_table_init(struct pci_prt_table *);
bool pci_prt_table_record(struct pci_prt_table *, uint64_t, unsigned,
    uint32_t, unsigned);
void pci_prt_table_unavailable(struct pci_prt_table *, uint64_t, unsigned);
int pci_prt_table_get(const struct pci_prt_table *, unsigned, unsigned,
    unsigned *);

#endif /* !_DRIVERS_ACPI_PCI_PRT_H */
