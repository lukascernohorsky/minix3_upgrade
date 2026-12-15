/* SPDX-License-Identifier: BSD-2-Clause */
#ifndef MINIX_EFI_IMAGE_H
#define MINIX_EFI_IMAGE_H

#include "minix_mb1.h"

/* A bounded file reader. The callback must return 0 only for a complete read.
 * Production uses libsa open/fstat/lseek/read; tests can use ordinary files. */
struct minix_image_reader {
	void *cookie;
	UINT64 size;
	int (*read)(void *, UINT64, void *, UINTN);
};

struct minix_image {
	EFI_PHYSICAL_ADDRESS base;
	UINTN pages;
	UINT32 entry;
};

/* The current MINIX i386 linker script places the kernel at physical 4 MiB. */
#define MINIX_KERNEL_BASE 0x00400000U
#define MINIX_KERNEL_MAX_BYTES (64U * 1024U * 1024U)

EFI_STATUS minix_efi_load_kernel(EFI_BOOT_SERVICES *,
    const struct minix_image_reader *, struct minix_image *);
EFI_STATUS minix_efi_load_module(EFI_BOOT_SERVICES *,
    const struct minix_image_reader *, struct minix_image *,
    struct minix_mb1_module *);
void minix_efi_free_image(EFI_BOOT_SERVICES *, struct minix_image *);

#endif
