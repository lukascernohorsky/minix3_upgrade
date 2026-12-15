/* SPDX-License-Identifier: BSD-2-Clause */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "minix_mb1.h"

struct descriptor {
	EFI_MEMORY_DESCRIPTOR d;
	UINT64 extra;
};

static struct descriptor
desc(UINT32 type, UINT64 base, UINT64 pages, UINT64 attrs)
{
	struct descriptor x = {0};
	x.d.Type = type;
	x.d.PhysicalStart = base;
	x.d.NumberOfPages = pages;
	x.d.Attribute = attrs;
	return x;
}

int
main(void)
{
	struct minix_mb1_handoff h;
	struct minix_mb1_module mods[2] = {
		{0x300000, 0x301000, 0, 123},
		{0x302000, 0x303000, 0, 0}
	};
	struct descriptor d[] = {
		desc(EfiConventionalMemory, 0x102000, 2, EFI_MEMORY_WB),
		desc(EfiACPIReclaimMemory, 0x104000, 1, EFI_MEMORY_WB),
		desc(EfiConventionalMemory, 0, 160, EFI_MEMORY_WB),
		desc(EfiBootServicesData, 0x100000, 2, EFI_MEMORY_WB),
		desc(EfiLoaderData, 0x105000, 1, EFI_MEMORY_WB),
		desc(EfiConventionalMemory, 0x106000, 1,
		    EFI_MEMORY_WB | EFI_MEMORY_RUNTIME),
		desc(EfiACPIMemoryNVS, 0x107000, 1, EFI_MEMORY_WB),
		desc(EfiUnusableMemory, 0x108000, 1, 0),
		desc(EfiMemoryMappedIO, 0x109000, 1, 0),
		desc(EfiConventionalMemory, 0xffffe000ULL, 3, EFI_MEMORY_WB),
		desc(EfiConventionalMemory, 0x100001000ULL, 1, EFI_MEMORY_WB),
	};
	char longline[1025];
	struct descriptor many[MINIX_MB1_MAX_MAP + 1];

	assert(minix_mb1_init(&h, 0x200000, "rootdev=ram", mods, 2) == 0);
	assert(h.info.flags == 0x0c && h.info.mods_count == 2);
	assert(h.info.mods_addr == 0x200080 && h.modules[0].reserved == 0);
	assert(h.info.cmdline == 0x200000 + __builtin_offsetof(
	    struct minix_mb1_handoff, cmdline));
	assert(h.cmdline[1023] == 0 && h.info.unused[18] == 0);
	assert(minix_mb1_convert_map(&h, d, sizeof(d), sizeof(d[0])) == 0);
	assert(h.info.flags == 0x4d && h.info.mmap_length == 8 * 24);
	assert(h.info.mem_lower == 640 && h.info.mem_upper == 16);
	assert(h.map[0].size == 20 && h.map[1].length == 0x4000);
	assert(h.map[2].type == 3 && h.map[3].type == 2 &&
	    h.map[3].length == 0x2000 && h.map[4].type == 4 &&
	    h.map[5].type == 5 && h.map[6].type == 2);
	assert(h.map[7].base == 0xffffe000ULL && h.map[7].length == 4096);
	assert(minix_mb1_convert_map(&h, d, sizeof(d)-1, sizeof(d[0])) == -1);
	assert((h.info.flags & 0x40) == 0 && h.info.mmap_length == 0);
	assert(minix_mb1_convert_map(&h, d, sizeof(d), 8) == -1);
	d[0].d.PhysicalStart = 0x100000;
	assert(minix_mb1_convert_map(&h, d, sizeof(d), sizeof(d[0])) == -1);
	d[0].d.PhysicalStart = 0x102001;
	assert(minix_mb1_convert_map(&h, d, sizeof(d), sizeof(d[0])) == -1);
	d[0].d.PhysicalStart = 0x102000;
	d[0].d.NumberOfPages = ~(UINT64)0;
	assert(minix_mb1_convert_map(&h, d, sizeof(d), sizeof(d[0])) == -1);
	for (unsigned i = 0; i < MINIX_MB1_MAX_MAP + 1; i++)
		many[i] = desc(EfiConventionalMemory, 0x100000 + i*8192,
		    1, EFI_MEMORY_WB);
	assert(minix_mb1_convert_map(&h, many, sizeof(many), sizeof(many[0])) == -1);
	d[0] = desc(EfiLoaderCode, 0x100000, 1, EFI_MEMORY_WB);
	assert(minix_mb1_convert_map(&h, d, sizeof(d[0]), sizeof(d[0])) == -1);
	assert(minix_mb1_init(&h, 0x100000000ULL, "", mods, 2) == -1);
	assert(minix_mb1_init(&h, 0x200000, "", mods, 20) == -1);
	assert(minix_mb1_init(&h, 0x200000, "", mods, 0) == -1);
	mods[1].start = mods[0].start;
	assert(minix_mb1_init(&h, 0x200000, "", mods, 2) == -1);
	mods[1].start = 0x200000;
	assert(minix_mb1_init(&h, 0x200000, "", mods, 2) == -1);
	mods[1].start = 0x302000;
	memset(longline, 'x', sizeof(longline));
	longline[sizeof(longline)-1] = 0;
	assert(minix_mb1_init(&h, 0x200000, longline, mods, 2) == -1);
	puts("MINIX Multiboot v1 wire and EFI memory-map tests passed");
	return 0;
}
