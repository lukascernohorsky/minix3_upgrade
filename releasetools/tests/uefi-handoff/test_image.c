/* SPDX-License-Identifier: BSD-2-Clause */
#define _GNU_SOURCE
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include "minix_efi_image.h"

static UINT64 next = 0x20000000;
static unsigned allocs, frees;
static int fail_read;

static EFI_STATUS EFIAPI
allocate(EFI_ALLOCATE_TYPE type, EFI_MEMORY_TYPE kind, UINTN pages,
    EFI_PHYSICAL_ADDRESS *addr)
{
	void *p;
	(void)kind;
	if (type == AllocateMaxAddress) {
		*addr = next;
		next += pages * 4096;
	} else if (type != AllocateAddress)
		return EFI_INVALID_PARAMETER;
	p = mmap((void *)(UINTN)*addr, pages * 4096, PROT_READ | PROT_WRITE,
	    MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE, -1, 0);
	if (p == MAP_FAILED)
		return EFI_OUT_OF_RESOURCES;
	memset(p, 0xa5, pages * 4096);
	allocs++;
	return EFI_SUCCESS;
}

static EFI_STATUS EFIAPI
release(EFI_PHYSICAL_ADDRESS base, UINTN pages)
{
	assert(munmap((void *)(UINTN)base, pages * 4096) == 0);
	frees++;
	return EFI_SUCCESS;
}

struct file { FILE *fp; };
static int
read_file(void *cookie, UINT64 off, void *p, UINTN n)
{
	struct file *f = cookie;
	if (fail_read && n > 4096)
		return -1;
	return fseeko(f->fp, (off_t)off, SEEK_SET) != 0 ||
	    fread(p, 1, n, f->fp) != n;
}

static UINT32
u32(const unsigned char *p)
{
	return p[0] | (UINT32)p[1]<<8 | (UINT32)p[2]<<16 | (UINT32)p[3]<<24;
}

static void
open_reader(const char *path, struct file *f, struct minix_image_reader *r)
{
	f->fp = fopen(path, "rb");
	assert(f->fp != NULL);
	assert(fseeko(f->fp, 0, SEEK_END) == 0);
	r->size = ftello(f->fp);
	r->read = read_file;
	r->cookie = f;
}

int
main(int argc, char **argv)
{
	EFI_BOOT_SERVICES bs = {0};
	struct file f;
	struct minix_image_reader r;
	struct minix_image kernel, mods[12], bad;
	struct minix_mb1_module desc[12];
	unsigned char eh[52], ph[32], *bytes;
	UINT32 i, j, off, count, pa, size, mem;
	UINT64 full;
	assert(argc == 14);
	bs.AllocatePages = allocate;
	bs.FreePages = release;
	open_reader(argv[1], &f, &r);
	assert(minix_efi_load_kernel(&bs, &r, &kernel) == EFI_SUCCESS);
	assert(kernel.base == MINIX_KERNEL_BASE && kernel.entry >= kernel.base);
	assert(!read_file(&f, 0, eh, sizeof(eh)));
	off = u32(eh+28);
	count = eh[44] | (UINT32)eh[45]<<8;
	for (i = 0; i < count; i++) {
		assert(!read_file(&f, off+i*32, ph, 32));
		if (u32(ph) != 1 || !u32(ph+20))
			continue;
		pa = u32(ph+12); size = u32(ph+16); mem = u32(ph+20);
		bytes = malloc(size ? size : 1);
		assert(bytes && !read_file(&f, u32(ph+4), bytes, size));
		assert(!memcmp(bytes, (void *)(UINTN)pa, size));
		free(bytes);
		for (j = size; j < mem; j++)
			assert(!((unsigned char *)(UINTN)pa)[j]);
	}
	printf("Kernel loaded at %llx, entry %x, %lu pages\n",
	    (unsigned long long)kernel.base, kernel.entry, (unsigned long)kernel.pages);
	minix_efi_free_image(&bs, &kernel);
	full = r.size;
	r.size = 52;
	assert(EFI_ERROR(minix_efi_load_kernel(&bs, &r, &bad)));
	assert(bad.pages == 0);
	r.size = full;
	fail_read = 1;
	assert(EFI_ERROR(minix_efi_load_kernel(&bs, &r, &bad)));
	assert(bad.pages == 0);
	fail_read = 0;
	fclose(f.fp);
	for (i = 0; i < 12; i++) {
		open_reader(argv[i+2], &f, &r);
		assert(minix_efi_load_module(&bs, &r, &mods[i], &desc[i]) == EFI_SUCCESS);
		assert(desc[i].end - desc[i].start == r.size);
		bytes = malloc(r.size);
		assert(bytes && !read_file(&f, 0, bytes, r.size));
		assert(!memcmp(bytes, (void *)(UINTN)desc[i].start, r.size));
		free(bytes);
		for (j = (UINT32)r.size; j < mods[i].pages*4096; j++)
			assert(!((unsigned char *)(UINTN)mods[i].base)[j]);
		fclose(f.fp);
	}
	for (i = 0; i < 12; i++)
		minix_efi_free_image(&bs, &mods[i]);
	assert(allocs == frees);
	puts("Real MINIX kernel and 12 boot modules loaded and verified");
	return 0;
}
