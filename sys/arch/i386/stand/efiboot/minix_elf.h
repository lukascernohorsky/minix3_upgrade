/* ELF32 load-plan validation for MINIX's fixed physical-address kernel. */
#ifndef MINIX_EFI_ELF_H
#define MINIX_EFI_ELF_H
#include <stdint.h>
#include <stddef.h>

#define MX_ELF_MAX_PH 32
#define MX_ELF_PHYS_BASE UINT32_C(0x00400000)
#define MX_ELF_MAX_SPAN UINT32_C(0x08000000)
#define MX_ELF_FILE_LIMIT UINT32_C(0x08000000)
#define MX_PT_LOAD 1
#define MX_PF_X 1

/* The EFI targets are little-endian x86; these are ELF32 wire layouts. */
struct mx_elf32_ehdr {
	uint8_t ident[16];
	uint16_t type, machine;
	uint32_t version, entry, phoff, shoff, flags;
	uint16_t ehsize, phentsize, phnum, shentsize, shnum, shstrndx;
};
struct mx_elf32_phdr {
	uint32_t type, offset, vaddr, paddr, filesz, memsz, flags, align;
};
struct mx_elf_plan {
	uint32_t base, end, entry;
};
_Static_assert(sizeof(struct mx_elf32_ehdr) == 52, "ELF32 header");
_Static_assert(sizeof(struct mx_elf32_phdr) == 32, "ELF32 program header");

static inline int
mx_elf_header_ok(const struct mx_elf32_ehdr *h, uint64_t size)
{
	return size >= sizeof(*h) && size <= MX_ELF_FILE_LIMIT &&
	    h->ident[0] == 0x7f && h->ident[1] == 'E' &&
	    h->ident[2] == 'L' && h->ident[3] == 'F' &&
	    h->ident[4] == 1 && h->ident[5] == 1 && h->ident[6] == 1 &&
	    h->type == 2 && h->machine == 3 && h->version == 1 &&
	    h->ehsize == sizeof(*h) && h->phentsize == sizeof(struct mx_elf32_phdr) &&
	    h->phnum > 0 && h->phnum <= MX_ELF_MAX_PH &&
	    h->phoff >= sizeof(*h) &&
	    (uint64_t)h->phoff + (uint64_t)h->phnum * h->phentsize <= size;
}

static inline int
mx_elf_plan(const struct mx_elf32_ehdr *h, const struct mx_elf32_phdr *p,
    uint64_t size, struct mx_elf_plan *plan)
{
	uint64_t low = UINT64_MAX, high = 0, end, other_end, entry = 0;
	unsigned int i, j, entries = 0;
	if (!mx_elf_header_ok(h, size))
		return -1;
	for (i = 0; i < h->phnum; i++) {
		if (p[i].type != MX_PT_LOAD || p[i].memsz == 0) {
			if (p[i].type == MX_PT_LOAD && p[i].filesz != 0)
				return -1;
			continue;
		}
		end = (uint64_t)p[i].paddr + p[i].memsz;
		if (p[i].filesz > p[i].memsz ||
		    (uint64_t)p[i].offset + p[i].filesz > size ||
		    p[i].paddr < MX_ELF_PHYS_BASE ||
		    end > (uint64_t)MX_ELF_PHYS_BASE + MX_ELF_MAX_SPAN ||
		    (uint64_t)p[i].vaddr + p[i].memsz > UINT64_C(0x100000000))
			return -1;
		for (j = 0; j < i; j++) {
			if (p[j].type != MX_PT_LOAD || p[j].memsz == 0)
				continue;
			other_end = (uint64_t)p[j].paddr + p[j].memsz;
			if (p[i].paddr < other_end && p[j].paddr < end)
				return -1;
		}
		if (p[i].paddr < low)
			low = p[i].paddr;
		if (end > high)
			high = end;
		/* Entry must lie in file-backed executable bytes, not BSS. */
		if ((p[i].flags & MX_PF_X) && h->entry >= p[i].vaddr &&
		    (uint64_t)h->entry < (uint64_t)p[i].vaddr + p[i].filesz) {
			entry = (uint64_t)p[i].paddr + h->entry - p[i].vaddr;
			entries++;
		}
	}
	if (low != MX_ELF_PHYS_BASE || high <= low || entries != 1)
		return -1;
	plan->base = (uint32_t)low;
	plan->end = (uint32_t)((high + 4095) & ~UINT64_C(4095));
	plan->entry = (uint32_t)entry;
	return 0;
}
#endif
