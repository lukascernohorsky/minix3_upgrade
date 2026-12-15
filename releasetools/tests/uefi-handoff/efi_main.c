/* SPDX-License-Identifier: BSD-2-Clause
 * Minimal EFI test application; not a production bootloader.
 */
#include <efi.h>

extern const unsigned char minix_multiboot1_start[], minix_multiboot1_end[];
extern const unsigned char test_payload_start[], test_payload_end[];
typedef void (__attribute__((sysv_abi)) *handoff_fn)(UINT64, UINT64, UINT64);

static UINT64 map_buffer[8192];
/* Force a PE base relocation so OVMF can relocate the application. */
static void *volatile reloc_anchor = map_buffer;

static void
copy_bytes(volatile unsigned char *dst, const unsigned char *src, UINTN size)
{
	while (size-- != 0)
		*dst++ = *src++;
}

static void
fail(void)
{
	__asm__ volatile ("outl %0, %w1" : : "a"(0x11U), "Nd"(0xf4));
	for (;;)
		__asm__ volatile ("cli; hlt");
}

EFI_STATUS EFIAPI
efi_main(EFI_HANDLE image, EFI_SYSTEM_TABLE *st)
{
	EFI_BOOT_SERVICES *bs = st->BootServices;
	EFI_PHYSICAL_ADDRESS base = 0xffffffffULL;
	EFI_STATUS status;
	UINTN size, key, desc_size, attempt;
	UINT32 version;
	UINTN code_len = (UINTN)minix_multiboot1_end -
	    (UINTN)minix_multiboot1_start;
	UINTN payload_len = (UINTN)test_payload_end - (UINTN)test_payload_start;
	unsigned char *mem;

	if (reloc_anchor != map_buffer || code_len == 0 || code_len > 4096 ||
	    payload_len == 0 || payload_len > 4096)
		fail();
	status = bs->AllocatePages(AllocateMaxAddress, EfiLoaderCode, 4, &base);
	if (EFI_ERROR(status) || base > 0xffffbfffULL)
		fail();
	mem = (unsigned char *)(UINTN)base;
	copy_bytes(mem, minix_multiboot1_start, code_len);
	copy_bytes(mem + 4096, test_payload_start, payload_len);
	*(volatile UINT32 *)(mem + 8192) = 0x1234abcdU;

	/* All allocations are complete; refresh the key on a stale-map retry. */
	for (attempt = 0; attempt < 2; attempt++) {
		size = sizeof(map_buffer);
		status = bs->GetMemoryMap(&size,
		    (EFI_MEMORY_DESCRIPTOR *)map_buffer, &key, &desc_size,
		    &version);
		if (EFI_ERROR(status))
			fail();
		status = bs->ExitBootServices(image, key);
		if (!EFI_ERROR(status)) {
			((handoff_fn)(UINTN)base)(base + 4096, base + 8192,
			    base + 16384);
			fail();
		}
		if (status != EFI_INVALID_PARAMETER)
			fail();
	}
	fail();
	return EFI_LOAD_ERROR;
}
