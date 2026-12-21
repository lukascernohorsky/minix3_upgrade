/* Single-segment xHCI command ring bookkeeping. Caller serializes access.
 * The last TRB is reserved for a Link TRB with Toggle Cycle set.
 * No DMA or doorbell writes here. Quiesce hardware before reinitializing.
 */
#ifndef MINIX_XHCI_RING_H
#define MINIX_XHCI_RING_H
#include <stdint.h>
#include <errno.h>

struct xhci_ring {
	uint32_t slots, put, take, used;
	uint32_t generation;
	unsigned cycle;
};

struct xhci_ticket {
	uint32_t index, generation;
	unsigned cycle, wrap;
};

static inline int
xhci_ring_init(struct xhci_ring *r, uint32_t entries, uint32_t generation)
{
	/* A single 64 KiB segment holds at most 4096 16-byte TRBs. */
	if (entries < 16 || entries > 4096 || generation == 0)
		return EINVAL;
	r->slots = entries - 1;
	r->put = r->take = r->used = 0;
	r->generation = generation;
	r->cycle = 1;
	return 0;
}

static inline int
xhci_ring_reserve(struct xhci_ring *r, struct xhci_ticket *t)
{
	/* Keep one usable slot empty to distinguish full from empty. */
	if (r->used >= r->slots - 1)
		return EAGAIN;
	t->index = r->put;
	t->generation = r->generation;
	t->cycle = r->cycle;
	t->wrap = ++r->put == r->slots;
	if (t->wrap) {
		r->put = 0;
		r->cycle ^= 1;
	}
	r->used++;
	return 0;
}

/* Retire in FIFO order using the saved submission ticket. The cycle on
 * the event ring is unrelated to the producer cycle on this ring. */
static inline int
xhci_ring_retire(struct xhci_ring *r, const struct xhci_ticket *t)
{
	unsigned consumer_cycle = r->cycle ^ (r->take > r->put);

	if (!r->used || t->generation != r->generation ||
	    t->index != r->take || t->cycle != consumer_cycle)
		return EINVAL;
	if (++r->take == r->slots)
		r->take = 0;
	r->used--;
	return 0;
}
#endif
