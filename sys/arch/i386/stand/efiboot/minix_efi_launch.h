/* SPDX-License-Identifier: BSD-2-Clause */
#ifndef MINIX_EFI_LAUNCH_H
#define MINIX_EFI_LAUNCH_H

#include "minix_mb1.h"

/*
 * The caller has already loaded the i386 kernel and modules into EFI
 * allocated physical memory. Returns an EFI error only before the first
 * ExitBootServices attempt. Successful launch never returns.
 */
EFI_STATUS minix_efi_launch(EFI_BOOT_SERVICES *, EFI_HANDLE, UINT32,
    const char *, const struct minix_mb1_module *, UINTN);

#endif
