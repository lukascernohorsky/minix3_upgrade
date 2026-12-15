/* SPDX-License-Identifier: BSD-2-Clause */
#ifndef MINIX_EFI_BOOT_H
#define MINIX_EFI_BOOT_H
#include "minix_efi_image.h"

struct minix_boot_files {
	void *cookie;
	EFI_STATUS (*open)(void *, const char *, struct minix_image_reader *);
	void (*close)(void *, struct minix_image_reader *);
	void (*progress)(void *, const char *, UINTN);
};

/* Boot the current MINIX i386 release layout: kernel and 12 sibling
 * system servers in their required order. Return only before EFI exit. */
EFI_STATUS minix_efi_boot(EFI_BOOT_SERVICES *, EFI_HANDLE,
    const struct minix_boot_files *, const char *, const char *);
#endif
