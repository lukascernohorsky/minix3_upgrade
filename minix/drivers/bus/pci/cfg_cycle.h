#ifndef PCI_CFG_CYCLE_H
#define PCI_CFG_CYCLE_H
#include <stdint.h>

struct pci_cfg_io {
	void *ctx;
	int (*select)(void *, uint32_t);
	int (*read)(void *, unsigned, unsigned, uint32_t *);
	int (*write)(void *, unsigned, unsigned, uint32_t);
};

/* Configuration mechanism 1. PCI server serializes all cycles. The
 * selector is always deselected after an attempted select. Never perform
 * a data-port operation after a failed select. A failed read does not
 * alter the output value; actual all-ones hardware data is not an error. */
int pci_cfg_cycle(const struct pci_cfg_io *, unsigned, unsigned, unsigned,
	unsigned, unsigned, int, uint32_t *);

#endif
