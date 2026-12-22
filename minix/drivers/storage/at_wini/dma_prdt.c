#include "dma_prdt.h"

int
ata_dma_append(struct prdte *table, unsigned capacity, unsigned *used,
	uint64_t physical, uint64_t bytes)
{
	uint64_t cursor, remaining, chunk, need;
	unsigned i;
	if (!table || !used || *used > capacity || !bytes ||
	    ((physical | bytes) & 1) || physical > UINT32_MAX ||
	    bytes - 1 > UINT32_MAX - physical)
		return 0;
	/* Validate capacity before any write, even on a fragmented span. */
	need = ((physical & 0xffffU) + bytes + 0xffffU) / 0x10000U;
	if (need > capacity - *used)
		return 0;
	cursor = physical;
	remaining = bytes;
	i = *used;
	while (remaining) {
		chunk = 0x10000U - (cursor & 0xffffU);
		if (chunk > remaining)
			chunk = remaining;
		table[i].prdte_base = (uint32_t)cursor;
		table[i].prdte_count = (uint16_t)chunk;
		table[i].prdte_reserved = 0;
		table[i].prdte_flags = 0;
		i++;
		cursor += chunk;
		remaining -= chunk;
	}
	*used = i;
	return 1;
}
