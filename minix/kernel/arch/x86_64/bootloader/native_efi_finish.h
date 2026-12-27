#ifndef MINIX_AMD64_NATIVE_EFI_FINISH_H
#define MINIX_AMD64_NATIVE_EFI_FINISH_H
#include <efi.h>
#include "native_loader.h"
/* Loader file reading/EFI page allocation must already be complete. This
 * actual firmware boundary obtains the final map and leaves Boot Services.
 * Before the first ExitBootServices attempt, a failure may return EFI_STATUS;
 * after an attempt, it never returns to firmware. */
EFI_STATUS amd64_native_efi_finish(EFI_HANDLE,EFI_BOOT_SERVICES *,
    struct amd64_loader_input *,struct amd64_native_handoff *,void *,size_t);
#endif
