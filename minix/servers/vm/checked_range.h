#ifndef MINIX_VM_CHECKED_RANGE_H
#define MINIX_VM_CHECKED_RANGE_H

#include <stdint.h>

/* Keep intermediate arithmetic outside the target address width. The
 * caller supplies that width's maximum so host tests can exercise i386. */
static inline int
vm_checked_round_up(uint64_t value, uint64_t page, uint64_t max,
    uint64_t *rounded)
{
	uint64_t rem, pad;

	if (!page || value > max) return 0;
	rem = value % page;
	pad = rem ? page - rem : 0;
	if (pad > max - value) return 0;
	*rounded = value + pad;
	return 1;
}

/* Return an aligned, nonempty range with a representable exclusive end.
 * In particular, never turn an overflowing length into a small mapping. */
static inline int
vm_checked_page_range(uint64_t start, uint64_t length, uint64_t page,
    uint64_t max, uint64_t *base, uint64_t *size)
{
	uint64_t off, aligned, rounded;

	if (!page || !length || start > max || length > max)
		return 0;
	off = start % page;
	aligned = start - off;
	if (length > max - off ||
	    !vm_checked_round_up(length + off, page, max, &rounded) ||
	    rounded > max - aligned)
		return 0;
	*base = aligned;
	*size = rounded;
	return 1;
}

/* Validate the shape before touching page references or region metadata. */
static inline int
vm_unmap_shape(uint64_t total, uint64_t offset, uint64_t len, uint64_t page)
{
	return page && len && !(offset % page) && !(len % page) &&
	    offset <= total && len <= total - offset &&
	    (offset == 0 || len == total - offset);
}

#endif
