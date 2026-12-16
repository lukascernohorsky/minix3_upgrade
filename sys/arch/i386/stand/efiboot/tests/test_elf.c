#include "../minix_elf.h"
#include <assert.h>
#include <string.h>
#include <stdio.h>

int main(void)
{
	struct mx_elf32_ehdr h = {0};
	struct mx_elf32_phdr p[2] = {0};
	struct mx_elf_plan plan;
	h.ident[0] = 0x7f; h.ident[1] = 'E'; h.ident[2] = 'L'; h.ident[3] = 'F';
	h.ident[4] = h.ident[5] = h.ident[6] = 1;
	h.type = 2; h.machine = 3; h.version = 1; h.ehsize = sizeof(h);
	h.phoff = sizeof(h); h.phnum = 2; h.phentsize = sizeof(p[0]);
	h.entry = 0x00400010;
	p[0] = (struct mx_elf32_phdr){1, 0x1000, 0x400000, 0x400000,
	    0x1000, 0x2000, 5, 4096};
	p[1] = (struct mx_elf32_phdr){1, 0x2000, 0xf0402000, 0x402000,
	    0x1000, 0x3001, 6, 4096};
	assert(mx_elf_plan(&h, p, 0x3000, &plan) == 0);
	assert(plan.base == 0x400000 && plan.end == 0x406000 && plan.entry == h.entry);
	h.ident[4] = 2; assert(mx_elf_plan(&h, p, 0x3000, &plan) < 0); h.ident[4] = 1;
	h.phnum = 33; assert(mx_elf_plan(&h, p, 0x3000, &plan) < 0); h.phnum = 2;
	h.entry = 0x401000; assert(mx_elf_plan(&h, p, 0x3000, &plan) < 0);
	h.entry = 0x400010;
	p[1].paddr = 0x401000; assert(mx_elf_plan(&h, p, 0x3000, &plan) < 0);
	p[1].paddr = 0x402000;
	assert(mx_elf_plan(&h, p, 0x2fff, &plan) < 0);
	p[1].filesz = 0x4000; assert(mx_elf_plan(&h, p, 0x8000, &plan) < 0);
	p[1].filesz = 0x1000;
	p[1].paddr = 0xfffff000; assert(mx_elf_plan(&h, p, 0x3000, &plan) < 0);
	puts("MINIX ELF32 physical load-plan validation passed");
	return 0;
}
