#include "dma_fence.h"

#define PCI_ID 0U
#define PCI_COMMAND 4U
#define PCI_CLASS_REV 8U
#define PCI_MASTER 4U

/* Initially restricted to the native USB2 laboratory controllers. */
static int
allowed(const struct pci_dma_identity *id)
{
	uint16_t d = id->product;
	if (id->owner <= 0 || id->bdf > 0xffffU || id->vendor != 0x8086)
		return 0;
	if (id->class_code == 0x0c0320)
		return d == 0x27cc || d == 0x293a || d == 0x293c;
	if (id->class_code == 0x0c0300)
		return (d >= 0x27c8 && d <= 0x27cb) ||
		    (d >= 0x2934 && d <= 0x2939) || d == 0x7020 || d == 0x7112;
	return 0;
}

static int
same(const struct pci_dma_identity *a, const struct pci_dma_identity *b)
{
	return a->owner == b->owner && a->bdf == b->bdf &&
	    a->vendor == b->vendor && a->product == b->product &&
	    a->class_code == b->class_code;
}

static enum pci_dma_result
validate(const struct pci_dma_backend *b, int32_t owner,
	const struct pci_dma_identity *expected, int must_stop,
	struct pci_dma_identity *observed)
{
	struct pci_dma_binding binding;
	uint32_t id, class_rev;
	if (!b || !b->binding || !b->read32 || owner <= 0)
		return PCI_DMA_INVALID;
	if (b->binding(b->ctx, &binding))
		return PCI_DMA_IO;
	if (!binding.reserved || !binding.exact_acl || !binding.owner_live ||
	    binding.id.owner != owner || !allowed(&binding.id))
		return PCI_DMA_DENIED;
	if (expected && !same(expected, &binding.id))
		return PCI_DMA_IDENTITY_CHANGED;
	if (must_stop && !binding.owner_stopped)
		return PCI_DMA_OWNER_RUNNING;
	if (b->read32(b->ctx, PCI_ID, &id) ||
	    b->read32(b->ctx, PCI_CLASS_REV, &class_rev))
		return PCI_DMA_IO;
	if (id == UINT32_MAX || class_rev == UINT32_MAX ||
	    (uint16_t)id != binding.id.vendor ||
	    (uint16_t)(id >> 16) != binding.id.product ||
	    (class_rev >> 8) != binding.id.class_code)
		return PCI_DMA_IDENTITY_CHANGED;
	if (observed)
		*observed = binding.id;
	return PCI_DMA_CAPTURED;
}

enum pci_dma_result
pci_dma_capture(const struct pci_dma_backend *b, int32_t owner,
	struct pci_dma_identity *out)
{
	if (!out)
		return PCI_DMA_INVALID;
	return validate(b, owner, 0, 0, out);
}

enum pci_dma_result
pci_dma_contain(const struct pci_dma_backend *b,
	const struct pci_dma_identity *expected)
{
	enum pci_dma_result rc;
	uint16_t before, current, after;
	if (!expected || !b || !b->read16 || !b->write16)
		return PCI_DMA_INVALID;
	/* Capture is not transferable between endpoints/BDFs. The caller
	 * must maintain a trusted RS freeze reservation throughout. */
	rc = validate(b, expected->owner, expected, 1, 0);
	if (rc != PCI_DMA_CAPTURED)
		return rc;
	if (b->read16(b->ctx, PCI_COMMAND, &before) || before == UINT16_MAX)
		return PCI_DMA_IO;
	if (before & PCI_MASTER) {
		/* Do not write PCI status (W1C), BAR, bridge or other bits. */
		rc = validate(b, expected->owner, expected, 1, 0);
		if (rc != PCI_DMA_CAPTURED)
			return rc;
		if (b->read16(b->ctx, PCI_COMMAND, &current) || current != before)
			return PCI_DMA_IO;
		if (b->write16(b->ctx, PCI_COMMAND, before & ~PCI_MASTER))
			return PCI_DMA_IO;
	}
	if (b->read16(b->ctx, PCI_COMMAND, &after) || after == UINT16_MAX)
		return PCI_DMA_IO;
	if (after & PCI_MASTER)
		return PCI_DMA_MASTER_STILL_ON;
	if (after != (before & ~PCI_MASTER))
		return PCI_DMA_IO;
	rc = validate(b, expected->owner, expected, 1, 0);
	if (rc != PCI_DMA_CAPTURED)
		return rc;
	/* Clearing BME is NOT proof that posted/written transactions,
	 * controller queues, or IOMMU translations are drained. There
	 * is deliberately no "safe to reclaim" result in this module. */
	return PCI_DMA_MASTER_OFF_UNPROVEN;
}
