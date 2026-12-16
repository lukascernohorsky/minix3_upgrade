/* MINIX i386 Multiboot 1 wire format for the native EFI loader. */
#ifndef MINIX_EFI_MB1_H
#define MINIX_EFI_MB1_H
#include <stddef.h>
#include <stdint.h>

#define MB1_MAGIC 0x2badb002U
#define MB1_MEMORY 1U
#define MB1_CMDLINE 4U
#define MB1_MODULES 8U
#define MB1_MMAP 64U
#define MB1_MAX_MODULES 19U
#define MB1_LIMIT UINT64_C(0x100000000)

/* The i386 kernel copies its entire 120-byte information struct.
 * Unused legacy, VBE and framebuffer fields remain zero. */
struct mb1_info32 {
	uint32_t flags, mem_lower, mem_upper, boot_device;
	uint32_t cmdline, mods_count, mods_addr;
	uint32_t syms[4];
	uint32_t mmap_length, mmap_addr;
	uint8_t unused[68];
};
struct mb1_module32 {
	uint32_t start, end, string, reserved;
};
struct mb1_mmap32 {
	uint32_t size;
	uint64_t base, length;
	uint32_t type;
} __attribute__((__packed__));
_Static_assert(sizeof(struct mb1_info32) == 120, "MINIX i386 info ABI");
_Static_assert(offsetof(struct mb1_info32, mods_addr) == 24, "module pointer ABI");
_Static_assert(offsetof(struct mb1_info32, mmap_addr) == 48, "map pointer ABI");
_Static_assert(sizeof(struct mb1_module32) == 16, "module ABI");
_Static_assert(sizeof(struct mb1_mmap32) == 24, "map ABI");
_Static_assert(offsetof(struct mb1_mmap32, base) == 4, "packed map ABI");

/* Values are the standardized UEFI memory descriptor type numbers. */
enum mb1_efi_type {
	MB1_EFI_LOADER_CODE = 1, MB1_EFI_LOADER_DATA = 2,
	MB1_EFI_BOOT_CODE = 3, MB1_EFI_BOOT_DATA = 4,
	MB1_EFI_RUNTIME_CODE = 5, MB1_EFI_RUNTIME_DATA = 6,
	MB1_EFI_CONVENTIONAL = 7, MB1_EFI_UNUSABLE = 8,
	MB1_EFI_ACPI_RECLAIM = 9, MB1_EFI_ACPI_NVS = 10
};
#define MB1_EFI_WB UINT64_C(8)
#define MB1_EFI_RUNTIME UINT64_C(0x8000000000000000)

/* Convert one EFI descriptor. Return 1 for an emitted record, 0 for an
 * empty/out-of-range descriptor, -1 for malformed input.
 * Keep LoaderCode/Data reserved until the caller can prove that all
 * loader-owned metadata has been consumed by the kernel. */
static inline int
mb1_convert_range(struct mb1_mmap32 *out, uint32_t type,
    uint64_t base, uint64_t pages, uint64_t attributes)
{
	uint64_t length;
	uint32_t kind = 2; /* reserved */
	if (base % 4096 != 0 || pages > (UINT64_MAX - base) / 4096)
		return -1;
	if (pages == 0 || base >= MB1_LIMIT)
		return 0;
	length = pages * 4096;
	if (length > MB1_LIMIT - base)
		length = MB1_LIMIT - base;
	if (length == MB1_LIMIT)
		length -= 4096; /* cannot represent a 4 GiB length on i386 */
	if ((attributes & MB1_EFI_RUNTIME) == 0) {
		switch (type) {
		case MB1_EFI_CONVENTIONAL:
		case MB1_EFI_BOOT_CODE:
		case MB1_EFI_BOOT_DATA:
			if (attributes & MB1_EFI_WB)
				kind = 1;
			break;
		case MB1_EFI_ACPI_RECLAIM: kind = 3; break;
		case MB1_EFI_ACPI_NVS: kind = 4; break;
		case MB1_EFI_UNUSABLE: kind = 5; break;
		default: break;
		}
	}
	/* The kernel uses size + sizeof(size) to advance the iterator. */
	out->size = 20;
	out->base = base;
	out->length = length;
	out->type = kind;
	return 1;
}

/* Validate all ranges before narrowing pointers. A 32-bit exclusive
 * module end cannot represent 0x100000000. */
static inline int
mb1_module_init(struct mb1_module32 *m, uint64_t start,
    uint64_t end, uint64_t string)
{
	if ((start & 4095) || start >= end || end >= MB1_LIMIT ||
	    string >= MB1_LIMIT)
		return -1;
	m->start = (uint32_t)start;
	m->end = (uint32_t)end;
	m->string = (uint32_t)string;
	m->reserved = 0;
	return 0;
}
#endif
