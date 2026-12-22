#ifndef VM_DMA_LEASE_H
#define VM_DMA_LEASE_H

#include <stdint.h>

/*
 * Internal VM policy: serialized in the VM event loop, not an IPC ABI.
 * Segment-zero PCI BDF is metadata, not trusted device authorization.
 * A retained range is never released by this stage, even on owner death.
 */
#define DMA_LEASE_PAGE 4096U
#define DMA_LEASE_MAX_PAGES 16U
#define DMA_LEASE_MAX 16U
#define DMA_LEASE_MAX_BYTES (DMA_LEASE_MAX * DMA_LEASE_MAX_PAGES * DMA_LEASE_PAGE)

enum dma_lease_state { DMA_LEASE_UNUSED, DMA_LEASE_ACTIVE, DMA_LEASE_QUARANTINED };
enum dma_lease_rc {
	DMA_LEASE_OK, DMA_LEASE_INVALID, DMA_LEASE_BUSY,
	DMA_LEASE_NOSPACE, DMA_LEASE_NOMEM, DMA_LEASE_STALE,
	DMA_LEASE_ALREADY, DMA_LEASE_CORRUPT
};

struct dma_lease {
	int32_t owner;          /* Full endpoint, including generation. */
	uint32_t bdf;           /* PCI segment zero, bus/dev/function. */
	uint32_t token;         /* Unique during this boot; zero invalid. */
	uint32_t physical;
	uint32_t bytes;
	enum dma_lease_state state;
};

struct dma_lease_table {
	struct dma_lease slots[DMA_LEASE_MAX];
	int poisoned;
};

/* A failing allocator must not retain pages. A successful allocator has
 * exclusively reserved and zeroed the entire range; it must never recycle
 * it on an owner mapping teardown. All operations are VM-serialized. */
typedef int (*dma_lease_allocator)(void *, unsigned, uint32_t *);

enum dma_lease_rc dma_lease_acquire(struct dma_lease_table *, int32_t,
	uint32_t, uint32_t, dma_lease_allocator, void *, struct dma_lease *);
enum dma_lease_rc dma_lease_quarantine(struct dma_lease_table *, int32_t,
	uint32_t, uint32_t);
unsigned dma_lease_owner_lost(struct dma_lease_table *, int32_t);
int dma_lease_has_owner(const struct dma_lease_table *, int32_t);
int dma_lease_has_any(const struct dma_lease_table *);

#endif
