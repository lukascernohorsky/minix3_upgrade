/* SPDX-License-Identifier: BSD-2-Clause */
#include "minix_efi_launch.h"

extern const unsigned char minix_multiboot1_start[], minix_multiboot1_end[];
typedef void (__attribute__((sysv_abi)) *minix_entry_fn)(UINT64, UINT64, UINT64);

#define PAGE_BYTES 4096U
#define HANDOFF_PAGES 2U
#define STACK_PAGES 4U
#define MAP_PAGES 16U
#define DATA_PAGES (HANDOFF_PAGES + STACK_PAGES + MAP_PAGES)

_Static_assert(sizeof(struct minix_mb1_handoff) <= HANDOFF_PAGES * PAGE_BYTES,
    "handoff pages too small");

static void __attribute__((noreturn))
stop(void)
{
	for (;;)
		__asm__ volatile ("cli; hlt");
}

static void
copy_code(volatile unsigned char *dst, const unsigned char *src, UINTN n)
{
	while (n-- != 0)
		*dst++ = *src++;
}

EFI_STATUS
minix_efi_launch(EFI_BOOT_SERVICES *bs, EFI_HANDLE image, UINT32 entry,
    const char *args, const struct minix_mb1_module *mods, UINTN count)
{
	EFI_PHYSICAL_ADDRESS code = MINIX_MB1_LIMIT - 1;
	EFI_PHYSICAL_ADDRESS data = MINIX_MB1_LIMIT - 1;
	EFI_STATUS status;
	UINTN size, key, stride, attempt;
	UINT32 version;
	UINTN code_len = (UINTN)minix_multiboot1_end -
	    (UINTN)minix_multiboot1_start;
	struct minix_mb1_handoff *mbi;
	EFI_MEMORY_DESCRIPTOR *map;
	UINT64 stack;

	if (bs == 0 || entry == 0 || entry >= MINIX_MB1_LIMIT ||
	    code_len == 0 || code_len > PAGE_BYTES)
		return EFI_INVALID_PARAMETER;
	status = uefi_call_wrapper(bs->AllocatePages, 4, AllocateMaxAddress,
	    EfiLoaderCode, 1, &code);
	if (EFI_ERROR(status))
		return status;
	status = uefi_call_wrapper(bs->AllocatePages, 4, AllocateMaxAddress,
	    EfiLoaderData, DATA_PAGES, &data);
	if (EFI_ERROR(status))
		goto free_code;
	if (code == 0 || code > MINIX_MB1_LIMIT - PAGE_BYTES ||
	    data == 0 || data > MINIX_MB1_LIMIT - DATA_PAGES * PAGE_BYTES) {
		status = EFI_INVALID_PARAMETER;
		goto free_data;
	}
	mbi = (struct minix_mb1_handoff *)(UINTN)data;
	stack = data + (HANDOFF_PAGES + STACK_PAGES) * PAGE_BYTES;
	map = (EFI_MEMORY_DESCRIPTOR *)(UINTN)stack;
	if (minix_mb1_init(mbi, data, args, mods, count)) {
		status = EFI_INVALID_PARAMETER;
		goto free_data;
	}
	copy_code((unsigned char *)(UINTN)code, minix_multiboot1_start, code_len);

	/*
	 * No allocations, console output or firmware calls other than
	 * GetMemoryMap/ExitBootServices after the first exit attempt.
	 * Validate and convert BEFORE exiting, so success guarantees a
	 * complete map; retry with a fresh map if the key became stale.
	 */
	for (attempt = 0; attempt < 2; attempt++) {
		size = MAP_PAGES * PAGE_BYTES;
		status = uefi_call_wrapper(bs->GetMemoryMap, 5, &size, map,
		    &key, &stride, &version);
		if (EFI_ERROR(status) || version != EFI_MEMORY_DESCRIPTOR_VERSION ||
		    size > MAP_PAGES * PAGE_BYTES ||
		    minix_mb1_convert_map(mbi, map, size, stride)) {
			if (attempt != 0)
				stop();
			if (!EFI_ERROR(status))
				status = EFI_LOAD_ERROR;
			goto free_data;
		}
		status = uefi_call_wrapper(bs->ExitBootServices, 2, image, key);
		if (!EFI_ERROR(status)) {
			((minix_entry_fn)(UINTN)code)(entry, data, stack);
			stop();
		}
		if (status != EFI_INVALID_PARAMETER)
			stop();
	}
	stop();

free_data:
	uefi_call_wrapper(bs->FreePages, 2, data, DATA_PAGES);
free_code:
	uefi_call_wrapper(bs->FreePages, 2, code, 1);
	return status;
}
