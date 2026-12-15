/* SPDX-License-Identifier: BSD-2-Clause */
#include "minix_mb1.h"

static void
clear_bytes(void *ptr, UINTN n)
{
	unsigned char *p = ptr;
	while (n-- != 0)
		*p++ = 0;
}

static void
copy_bytes(void *dst, const void *src, UINTN n)
{
	unsigned char *d = dst;
	const unsigned char *s = src;
	while (n-- != 0)
		*d++ = *s++;
}

int
minix_mb1_init(struct minix_mb1_handoff *h, UINT64 pa, const char *args,
    const struct minix_mb1_module *mods, UINTN count)
{
	UINTN i, j;
	if (h == 0)
		return -1;
	clear_bytes(h, sizeof(*h));
	if (pa == 0 || (pa & 3) != 0 ||
	    pa > MINIX_MB1_LIMIT - sizeof(*h) ||
	    args == 0 || mods == 0 || count == 0 ||
	    count > MINIX_MB1_MAX_MODULES)
		return -1;
	for (i = 0; i < count; i++) {
		if (mods[i].start == 0 || mods[i].start >= mods[i].end ||
		    mods[i].end > MINIX_MB1_LIMIT ||
		    (mods[i].start < pa + sizeof(*h) && pa < mods[i].end))
			return -1;
		for (j = 0; j < i; j++)
			if (mods[i].start < mods[j].end &&
			    mods[j].start < mods[i].end)
				return -1;
		h->modules[i] = mods[i];
		h->modules[i].reserved = 0;
	}
	for (i = 0; i < sizeof(h->cmdline); i++) {
		h->cmdline[i] = args[i];
		if (args[i] == 0)
			break;
	}
	if (i == sizeof(h->cmdline))
		return -1;
	h->info.cmdline = (UINT32)(pa +
	    __builtin_offsetof(struct minix_mb1_handoff, cmdline));
	h->info.mods_addr = (UINT32)(pa +
	    __builtin_offsetof(struct minix_mb1_handoff, modules));
	h->info.mods_count = (UINT32)count;
	h->info.mmap_addr = (UINT32)(pa +
	    __builtin_offsetof(struct minix_mb1_handoff, map));
	h->info.flags = MINIX_MB1_CMDLINE | MINIX_MB1_MODULES;
	return 0;
}

static UINT32
map_type(const EFI_MEMORY_DESCRIPTOR *d)
{
	/* Loader allocations stay reserved while MINIX consumes the MBI.
	 * Only write-back RAM without EFI runtime semantics is reclaimable. */
	if ((d->Attribute & EFI_MEMORY_RUNTIME) != 0)
		return 2;
	switch (d->Type) {
	case EfiConventionalMemory:
	case EfiBootServicesCode:
	case EfiBootServicesData:
		return (d->Attribute & EFI_MEMORY_WB) != 0 ? 1 : 2;
	case EfiACPIReclaimMemory:
		return 3;
	case EfiACPIMemoryNVS:
		return 4;
	case EfiUnusableMemory:
		return 5;
	default:
		return 2;
	}
}

int
minix_mb1_convert_map(struct minix_mb1_handoff *h, const void *raw,
    UINTN bytes, UINTN stride)
{
	const unsigned char *p = raw;
	EFI_MEMORY_DESCRIPTOR d;
	UINT64 base, end, low = 0, upper = 0x100000ULL;
	UINTN i, j, n = 0, merged = 0;
	UINT32 type;
	int available = 0;

	if (h == 0)
		return -1;
	h->info.flags &= ~(MINIX_MB1_MMAP | MINIX_MB1_MEMORY);
	h->info.mmap_length = 0;
	h->info.mem_lower = h->info.mem_upper = 0;
	if (raw == 0 || stride < sizeof(d) || bytes == 0 ||
	    bytes % stride != 0)
		return -1;
	for (i = 0; i < bytes; i += stride) {
		copy_bytes(&d, p + i, sizeof(d));
		base = d.PhysicalStart;
		if (d.NumberOfPages == 0)
			continue;
		if ((base & 4095) != 0 ||
		    d.NumberOfPages > (~(UINT64)0 - base) / 4096)
			return -1;
		end = base + d.NumberOfPages * 4096;
		/* MINIX i386 cannot represent an exclusive 4 GiB endpoint.
		 * Leave the last page and all higher memory inaccessible. */
		if (base >= MINIX_MB1_LIMIT)
			continue;
		if (end > MINIX_MB1_LIMIT)
			end = MINIX_MB1_LIMIT;
		type = map_type(&d);
		if (n == MINIX_MB1_MAX_MAP)
			return -1;
		j = n++;
		while (j != 0 && h->map[j - 1].base > base) {
			h->map[j] = h->map[j - 1];
			j--;
		}
		h->map[j].size = 20;
		h->map[j].base = base;
		h->map[j].length = end - base;
		h->map[j].type = type;
	}
	for (i = 0; i < n; i++) {
		struct minix_mb1_map *cur = &h->map[i];
		if (merged != 0) {
			struct minix_mb1_map *prev = &h->map[merged - 1];
			end = prev->base + prev->length;
			if (cur->base < end)
				return -1;
			if (cur->base == end && cur->type == prev->type) {
				prev->length += cur->length;
				continue;
			}
		}
		h->map[merged++] = *cur;
	}
	for (i = 0; i < merged; i++) {
		if (h->map[i].type != 1)
			continue;
		available = 1;
		base = h->map[i].base;
		end = base + h->map[i].length;
		if (base <= low && end > low)
			low = end < 0x100000ULL ? end : 0x100000ULL;
		if (base <= upper && end > upper)
			upper = end;
	}
	if (!available)
		return -1;
	h->info.mem_lower = (UINT32)(low / 1024);
	h->info.mem_upper = (UINT32)((upper - 0x100000ULL) / 1024);
	h->info.mmap_length = (UINT32)(merged * sizeof(h->map[0]));
	h->info.flags |= MINIX_MB1_MMAP | MINIX_MB1_MEMORY;
	return 0;
}
