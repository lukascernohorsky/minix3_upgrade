#ifndef MINIX_AUTOPART_REGIONS_H
#define MINIX_AUTOPART_REGIONS_H

/* Pure arithmetic shared by automatic partition discovery and host tests.
 * Use half-open ranges in uint64_t until the legacy int sector bounds have
 * been checked. The disk capacity is already limited by legacy_guard. */
#include <stdint.h>
#include <limits.h>
#include <stddef.h>
#include <stdlib.h>
#include <ctype.h>
#include <errno.h>

struct autopart_extent {
	uint64_t start, size;
	int used;
};

static inline int
autopart_extents_valid(const struct autopart_extent *entries, size_t count,
    uint64_t sectors)
{
	size_t i, j;
	uint64_t end;

	if (sectors < 2 || sectors > INT_MAX)
		return 0;
	for (i = 0; i < count; i++) {
		if (!entries[i].used) continue;
		if (entries[i].start == 0 || entries[i].start >= sectors ||
		    entries[i].size == 0 ||
		    entries[i].size > sectors - entries[i].start)
			return 0;
		end = entries[i].start + entries[i].size;
		for (j = 0; j < i; j++) {
			if (!entries[j].used) continue;
			if (entries[i].start < entries[j].start + entries[j].size &&
			    entries[j].start < end)
				return 0;
		}
	}
	return 1;
}

/* Clamp free interval [start,end) to CHS cylinder boundaries, retaining
 * the first-track exception. A tiny gap may disappear after rounding;
 * it must not wrap into an enormous unsigned free region. */
static inline int
autopart_align_free(uint64_t start, uint64_t end, unsigned track,
    unsigned cylinder, int *first, int *last)
{
	if (!track || !cylinder || start < track || end > INT_MAX ||
	    start >= end)
		return 0;
	if (start != track && start % cylinder)
		start += cylinder - start % cylinder;
	end -= end % cylinder;
	if (start >= end || end - start < 2)
		return 0;
	*first = (int)start;
	*last = (int)(end - 1);
	return 1;
}

/* Menu indices are untrusted input. Never narrow atol/scanf result or
 * accept a partially parsed selection before asking for confirmation. */
static inline int
autopart_parse_index(const char *text, int count, int *index)
{
	char *end;
	long n;

	errno = 0;
	n = strtol(text, &end, 10);
	if (errno || end == text || n < 0 || n >= count)
		return 0;
	while (isspace((unsigned char)*end)) end++;
	if (*end) return 0;
	*index = (int)n;
	return 1;
}

#endif
