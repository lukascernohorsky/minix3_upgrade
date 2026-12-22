#include "dma_lease.h"

static int
valid_span(uint32_t base, uint32_t bytes)
{
	return base && !(base & (DMA_LEASE_PAGE - 1)) &&
	    bytes && !(bytes & (DMA_LEASE_PAGE - 1)) &&
	    bytes <= DMA_LEASE_PAGE * DMA_LEASE_MAX_PAGES &&
	    bytes - 1 <= UINT32_MAX - base;
}

enum dma_lease_rc
dma_lease_acquire(struct dma_lease_table *table, int32_t owner,
	uint32_t bdf, uint32_t bytes, dma_lease_allocator allocate, void *ctx,
	struct dma_lease *result)
{
	struct dma_lease lease;
	unsigned i, empty = DMA_LEASE_MAX;
	if (!table || !result || !allocate || owner <= 0 ||
	    bdf > 0xffffU || !bytes || (bytes & (DMA_LEASE_PAGE - 1)) ||
	    bytes > DMA_LEASE_MAX_PAGES * DMA_LEASE_PAGE)
		return DMA_LEASE_INVALID;
	if (table->poisoned)
		return DMA_LEASE_CORRUPT;
	for (i = 0; i < DMA_LEASE_MAX; i++) {
		const struct dma_lease *old = &table->slots[i];
		if (old->state == DMA_LEASE_UNUSED) {
			if (empty == DMA_LEASE_MAX)
				empty = i;
		} else if (old->bdf == bdf)
			/* Also excludes a new owner after failed quiescence. */
			return DMA_LEASE_BUSY;
	}
	if (empty == DMA_LEASE_MAX)
		return DMA_LEASE_NOSPACE;
	lease.owner = owner;
	lease.bdf = bdf;
	lease.token = empty + 1U;
	lease.bytes = bytes;
	lease.physical = 0;
	lease.state = DMA_LEASE_QUARANTINED;
	if (allocate(ctx, bytes / DMA_LEASE_PAGE, &lease.physical))
		return DMA_LEASE_NOMEM;
	/* On an impossible allocator result, permanently retain the
	 * allocation and disable further leases. Never free an overlapping
	 * or otherwise untrustworthy physical range. */
	if (!valid_span(lease.physical, bytes))
		goto poison;
	for (i = 0; i < DMA_LEASE_MAX; i++) {
		const struct dma_lease *old = &table->slots[i];
		if (old->state != DMA_LEASE_UNUSED &&
		    ((uint64_t)lease.physical + bytes > old->physical) &&
		    ((uint64_t)old->physical + old->bytes > lease.physical))
			goto poison;
	}
	lease.state = DMA_LEASE_ACTIVE;
	table->slots[empty] = lease;
	*result = lease;
	return DMA_LEASE_OK;

poison:
	table->slots[empty] = lease;
	table->poisoned = 1;
	return DMA_LEASE_CORRUPT;
}

enum dma_lease_rc
dma_lease_quarantine(struct dma_lease_table *table, int32_t owner,
	uint32_t bdf, uint32_t token)
{
	struct dma_lease *lease;
	if (!table || owner <= 0 || bdf > 0xffffU ||
	    !token || token > DMA_LEASE_MAX)
		return DMA_LEASE_INVALID;
	lease = &table->slots[token - 1];
	if (lease->state == DMA_LEASE_UNUSED || lease->token != token ||
	    lease->owner != owner || lease->bdf != bdf)
		return DMA_LEASE_STALE;
	if (lease->state == DMA_LEASE_QUARANTINED)
		return DMA_LEASE_ALREADY;
	lease->state = DMA_LEASE_QUARANTINED;
	return DMA_LEASE_OK;
}

unsigned
dma_lease_owner_lost(struct dma_lease_table *table, int32_t owner)
{
	unsigned i, count = 0;
	if (!table || owner <= 0)
		return 0;
	for (i = 0; i < DMA_LEASE_MAX; i++)
		if (table->slots[i].state == DMA_LEASE_ACTIVE &&
		    table->slots[i].owner == owner) {
			table->slots[i].state = DMA_LEASE_QUARANTINED;
			count++;
		}
	return count;
}

int
dma_lease_has_owner(const struct dma_lease_table *table, int32_t owner)
{
	unsigned i;
	if (!table || owner <= 0)
		return 0;
	for (i = 0; i < DMA_LEASE_MAX; i++)
		if (table->slots[i].state != DMA_LEASE_UNUSED &&
		    table->slots[i].owner == owner)
			return 1;
	return 0;
}

int
dma_lease_has_any(const struct dma_lease_table *table)
{
	unsigned i;
	if (!table)
		return 0;
	if (table->poisoned)
		return 1;
	for (i = 0; i < DMA_LEASE_MAX; i++)
		if (table->slots[i].state != DMA_LEASE_UNUSED)
			return 1;
	return 0;
}
