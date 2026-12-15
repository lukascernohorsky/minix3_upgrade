/* SPDX-License-Identifier: BSD-2-Clause */
#include "minix_efi_image.h"

#define PAGE 4096U
#define EH_SIZE 52U
#define PH_SIZE 32U
#define MAX_PH 64U
#define MAX_MODULE_BYTES (64U * 1024U * 1024U)

struct segment {
	UINT32 offset, pa, filesz, memsz, flags;
};

static UINT32
le32(const unsigned char *p)
{
	return (UINT32)p[0] | (UINT32)p[1] << 8 |
	    (UINT32)p[2] << 16 | (UINT32)p[3] << 24;
}

static UINT32
le16(const unsigned char *p)
{
	return (UINT32)p[0] | (UINT32)p[1] << 8;
}

static int
read_at(const struct minix_image_reader *r, UINT64 off, void *p, UINTN n)
{
	return off > r->size || n > r->size - off ||
	    r->read(r->cookie, off, p, n) != 0;
}

static void
zero(void *p, UINTN n)
{
	volatile unsigned char *b = p;
	while (n-- != 0)
		*b++ = 0;
}

void
minix_efi_free_image(EFI_BOOT_SERVICES *bs, struct minix_image *img)
{
	if (img->pages != 0)
		uefi_call_wrapper(bs->FreePages, 2, img->base, img->pages);
	img->base = 0;
	img->pages = 0;
	img->entry = 0;
}

EFI_STATUS
minix_efi_load_kernel(EFI_BOOT_SERVICES *bs,
    const struct minix_image_reader *r, struct minix_image *out)
{
	unsigned char eh[EH_SIZE], ph[PH_SIZE], mb[4];
	struct segment seg[MAX_PH];
	UINT32 phoff, phnum, entry, top = MINIX_KERNEL_BASE, low = 0xffffffffU;
	UINT32 i, j, count = 0, flags, pa, filesz, memsz, off, align;
	UINT64 end, pages;
	EFI_PHYSICAL_ADDRESS base = MINIX_KERNEL_BASE;
	EFI_STATUS status;
	int executable = 0, multiboot = 0;

	if (!bs || !r || !r->read || !out)
		return EFI_INVALID_PARAMETER;
	zero(out, sizeof(*out));
	if (read_at(r, 0, eh, sizeof(eh)) ||
	    le32(eh) != 0x464c457fU || eh[4] != 1 || eh[5] != 1 ||
	    eh[6] != 1 || le16(eh + 16) != 2 || le16(eh + 18) != 3 ||
	    le32(eh + 20) != 1 || le16(eh + 40) != EH_SIZE ||
	    le16(eh + 42) != PH_SIZE)
		return EFI_LOAD_ERROR;
	entry = le32(eh + 24);
	phoff = le32(eh + 28);
	phnum = le16(eh + 44);
	if (phnum == 0 || phnum > MAX_PH || phoff < EH_SIZE ||
	    (UINT64)phoff + (UINT64)phnum * PH_SIZE > r->size)
		return EFI_LOAD_ERROR;

	/* Verify the Multiboot v1 header within the first 8192 file bytes.
	 * MINIX uses ELF program headers, not the a.out address override. */
	for (i = 0; i + 12 <= 8192 && (UINT64)i + 12 <= r->size; i += 4) {
		UINT32 checksum;
		if (read_at(r, i, mb, 4))
			return EFI_LOAD_ERROR;
		if (le32(mb) != 0x1badb002U)
			continue;
		if (read_at(r, i + 4, mb, 4))
			return EFI_LOAD_ERROR;
		flags = le32(mb);
		if (read_at(r, i + 8, mb, 4))
			return EFI_LOAD_ERROR;
		checksum = le32(mb);
		if ((UINT32)(0x1badb002U + flags + checksum) == 0 &&
		    (flags & ~3U) == 0) {
			multiboot = 1;
			break;
		}
	}
	if (!multiboot)
		return EFI_LOAD_ERROR;
	for (i = 0; i < phnum; i++) {
		if (read_at(r, (UINT64)phoff + i * PH_SIZE, ph, sizeof(ph)))
			return EFI_LOAD_ERROR;
		if (le32(ph) != 1)	/* PT_LOAD */
			continue;
		off = le32(ph + 4);
		pa = le32(ph + 12);	/* physical, not high virtual address */
		filesz = le32(ph + 16);
		memsz = le32(ph + 20);
		flags = le32(ph + 24);
		align = le32(ph + 28);
		end = (UINT64)pa + memsz;
		if (filesz > memsz || (UINT64)off + filesz > r->size ||
		    (align > 1 && ((align & (align - 1)) != 0 ||
		    (off & (align - 1)) != (le32(ph + 8) & (align - 1)))))
			return EFI_LOAD_ERROR;
		if (memsz == 0)
			continue;
		if (pa < MINIX_KERNEL_BASE ||
		    end > (UINT64)MINIX_KERNEL_BASE + MINIX_KERNEL_MAX_BYTES)
			return EFI_LOAD_ERROR;
		for (j = 0; j < count; j++)
			if (pa < (UINT64)seg[j].pa + seg[j].memsz &&
			    seg[j].pa < end)
				return EFI_LOAD_ERROR;
		seg[count++] = (struct segment){off, pa, filesz, memsz, flags};
		if (pa < low)
			low = pa;
		if (end > top)
			top = (UINT32)end;
		/* Entry must be in file-backed executable physical code. */
		if ((flags & 1U) && entry >= pa &&
		    (UINT64)entry < (UINT64)pa + filesz)
			executable = 1;
	}
	if (!executable || low != MINIX_KERNEL_BASE)
		return EFI_LOAD_ERROR;
	pages = ((UINT64)top - base + PAGE - 1) / PAGE;
	status = uefi_call_wrapper(bs->AllocatePages, 4, AllocateAddress,
	    EfiLoaderCode, (UINTN)pages, &base);
	if (EFI_ERROR(status))
		return status;
	out->base = base;
	out->pages = (UINTN)pages;
	if (base != MINIX_KERNEL_BASE) {
		minix_efi_free_image(bs, out);
		return EFI_LOAD_ERROR;
	}
	zero((void *)(UINTN)base, out->pages * PAGE);
	for (i = 0; i < count; i++) {
		if (seg[i].filesz != 0 &&
		    read_at(r, seg[i].offset, (void *)(UINTN)seg[i].pa,
		    seg[i].filesz)) {
			minix_efi_free_image(bs, out);
			return EFI_LOAD_ERROR;
		}
	}
	out->entry = entry;
	return EFI_SUCCESS;
}

EFI_STATUS
minix_efi_load_module(EFI_BOOT_SERVICES *bs,
    const struct minix_image_reader *r, struct minix_image *out,
    struct minix_mb1_module *mod)
{
	EFI_PHYSICAL_ADDRESS base = MINIX_MB1_LIMIT - 1;
	UINTN pages;
	EFI_STATUS status;

	if (!bs || !r || !r->read || !out || !mod)
		return EFI_INVALID_PARAMETER;
	zero(out, sizeof(*out));
	zero(mod, sizeof(*mod));
	if (r->size == 0 || r->size > MAX_MODULE_BYTES)
		return EFI_LOAD_ERROR;
	pages = (UINTN)((r->size + PAGE - 1) / PAGE);
	status = uefi_call_wrapper(bs->AllocatePages, 4, AllocateMaxAddress,
	    EfiLoaderData, pages, &base);
	if (EFI_ERROR(status))
		return status;
	out->base = base;
	out->pages = pages;
	if (base == 0 || (base & (PAGE - 1)) ||
	    base > MINIX_MB1_LIMIT - (UINT64)pages * PAGE ||
	    read_at(r, 0, (void *)(UINTN)base, (UINTN)r->size)) {
		minix_efi_free_image(bs, out);
		return EFI_LOAD_ERROR;
	}
	zero((void *)(UINTN)(base + r->size), pages * PAGE - (UINTN)r->size);
	mod->start = (UINT32)base;
	mod->end = (UINT32)(base + r->size);
	return EFI_SUCCESS;
}
