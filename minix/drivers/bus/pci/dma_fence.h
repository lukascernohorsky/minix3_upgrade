#ifndef PCI_DMA_FENCE_H
#define PCI_DMA_FENCE_H

#include <stdint.h>

/* Internal containment primitive, NOT a DMA-drain/reclaim certificate. */
enum pci_dma_result {
	PCI_DMA_INVALID, PCI_DMA_DENIED, PCI_DMA_IO,
	PCI_DMA_IDENTITY_CHANGED, PCI_DMA_OWNER_RUNNING,
	PCI_DMA_MASTER_STILL_ON, PCI_DMA_CAPTURED,
	PCI_DMA_MASTER_OFF_UNPROVEN
};

struct pci_dma_identity {
	int32_t owner;       /* Full endpoint/generation, not process slot. */
	uint32_t bdf;        /* Segment-zero PCI bus/device/function. */
	uint16_t vendor, product;
	uint32_t class_code; /* 24-bit base/subclass/programming interface. */
};

struct pci_dma_binding {
	struct pci_dma_identity id;
	int reserved, exact_acl, owner_live, owner_stopped;
};

struct pci_dma_backend {
	void *ctx;
	/* Snapshot the actual PCI inventory/reservation, unique exact RS
	 * ACL, and kernel endpoint status for this device. */
	int (*binding)(void *, struct pci_dma_binding *);
	int (*read32)(void *, unsigned, uint32_t *);
	int (*read16)(void *, unsigned, uint16_t *);
	int (*write16)(void *, unsigned, uint16_t);
};

enum pci_dma_result pci_dma_capture(const struct pci_dma_backend *,
	int32_t, struct pci_dma_identity *);
enum pci_dma_result pci_dma_contain(const struct pci_dma_backend *,
	const struct pci_dma_identity *);

#endif
