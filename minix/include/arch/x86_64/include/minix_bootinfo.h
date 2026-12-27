#ifndef MINIX_AMD64_BOOTINFO_H
#define MINIX_AMD64_BOOTINFO_H
#include <stdint.h>

/* Internal native kernel/VM handoff records, NOT Multiboot wire structs.
 * Firmware/loader input must be validated and converted by the kernel.
 * The module interval is half-open [mod_start, mod_end).
 */
#define MINIX_AMD64_MAX_MODULES 20
struct minix_amd64_boot_module {
    uint64_t mod_start, mod_end;
};
struct minix_amd64_boot_memory {
    uint64_t mm_base_addr, mm_length;
};
_Static_assert(sizeof(struct minix_amd64_boot_module) == 16,
    "native module record");
_Static_assert(sizeof(struct minix_amd64_boot_memory) == 16,
    "native memory record");
#endif
