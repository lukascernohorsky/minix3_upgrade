#ifndef MINIX_AMD64_BOOTSTRAP_MEMORY_TYPE_H
#define MINIX_AMD64_BOOTSTRAP_MEMORY_TYPE_H

#include <stdint.h>

/* Text for the descriptor types defined by the in-tree EFI headers.
 * Unknown/revision-specific values are not interpreted as usable memory.
 * This only returns a diagnostic label, not a memory policy. */
const char *amd64_efi_memory_type_name(uint32_t type);

#endif
