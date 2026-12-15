/* SPDX-License-Identifier: BSD-2-Clause
 * Minimal EFI test application; not a production bootloader.
 */
#include <efi.h>
#include "minix_efi_launch.h"

extern const unsigned char test_payload_start[], test_payload_end[];

static UINT64 reloc_storage;
/* Force a PE base relocation so OVMF can relocate the application. */
static void *volatile reloc_anchor = &reloc_storage;

static void
copy_bytes(volatile unsigned char *dst, const unsigned char *src, UINTN size)
{
	while (size-- != 0)
		*dst++ = *src++;
}

static void
stage(unsigned char c)
{
	__asm__ volatile ("outb %0, %w1" : : "a"(c), "Nd"(0xe9));
}

static void
fail(void)
{
	stage('F');
	__asm__ volatile ("outl %0, %w1" : : "a"(0x11U), "Nd"(0xf4));
	for (;;)
		__asm__ volatile ("cli; hlt");
}

EFI_STATUS EFIAPI
efi_main(EFI_HANDLE image, EFI_SYSTEM_TABLE *st)
{
	EFI_BOOT_SERVICES *bs = st->BootServices;
	EFI_PHYSICAL_ADDRESS base = MINIX_MB1_LIMIT - 1;
	EFI_STATUS status;
	UINTN payload_len = (UINTN)test_payload_end - (UINTN)test_payload_start;
	unsigned char *mem;
	struct minix_mb1_module mods[2];

	stage('E');
	if (reloc_anchor != &reloc_storage ||
	    payload_len == 0 || payload_len > 4096)
		fail();
	status = bs->AllocatePages(AllocateMaxAddress, EfiLoaderCode, 3, &base);
	if (EFI_ERROR(status) || base > MINIX_MB1_LIMIT - 12288)
		fail();
	mem = (unsigned char *)(UINTN)base;
	copy_bytes(mem, test_payload_start, payload_len);
	mods[0] = (struct minix_mb1_module){(UINT32)(base + 4096),
	    (UINT32)(base + 8192), 0, 0};
	mods[1] = (struct minix_mb1_module){(UINT32)(base + 8192),
	    (UINT32)(base + 12288), 0, 0};
	*(volatile UINT32 *)(mem + 4096) = 0x1234abcdU;
	*(volatile UINT32 *)(mem + 8192) = 0x5678efabU;
	stage('M');
	status = minix_efi_launch(bs, image, (UINT32)base, "rootdev=ram",
	    mods, 2);
	/* A returned status means launch failed before ExitBootServices. */
	(void)status;
	fail();
	return EFI_LOAD_ERROR;
}
