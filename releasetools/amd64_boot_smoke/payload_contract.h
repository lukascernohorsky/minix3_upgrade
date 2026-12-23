#ifndef MINIX_AMD64_SMOKE_PAYLOAD_CONTRACT_H
#define MINIX_AMD64_SMOKE_PAYLOAD_CONTRACT_H
#include <stdint.h>
#define SMOKE_MAGIC UINT64_C(0x4d494e4958534d4b)
#define SMOKE_VADDR UINT64_C(0x1000)
#define SMOKE_PAGE_SIZE UINT64_C(4096)
#define SMOKE_MAX_FILE_SIZE UINT64_C(65536)
#define SMOKE_MAP_PAGES UINT64_C(16)
#define SMOKE_STACK_PAGES UINT64_C(4)
#define SMOKE_CPU_TABLE_PAGES UINT64_C(2)
#define SMOKE_TABLE_PAGES UINT64_C(32)
#define SMOKE_DATA_PAGES (1 + SMOKE_MAP_PAGES + SMOKE_STACK_PAGES + SMOKE_CPU_TABLE_PAGES + SMOKE_TABLE_PAGES)
#define SMOKE_MAP_BYTES (SMOKE_MAP_PAGES * SMOKE_PAGE_SIZE)
#define SMOKE_MEMORY_DESCRIPTOR_VERSION 1u
#define SMOKE_EFI_LOADER_CODE 1u
#define SMOKE_EFI_LOADER_DATA 2u

/* Experimental handoff only, not a MINIX kernel ABI. Addresses refer to
 * firmware-owned mappings preserved across ExitBootServices in this VM. */
struct smoke_handoff {
    uint64_t magic;
    uint64_t data_base;
    uint64_t code_base;
    uint64_t map_addr;
    uint64_t map_size;
    uint64_t descriptor_size;
    uint32_t descriptor_version;
    uint32_t reserved;
    uint64_t stack_base;
};

/* Standard EFI descriptor prefix; the actual firmware stride may be larger. */
struct smoke_descriptor {
    uint32_t type;
    uint32_t pad;
    uint64_t physical_start;
    uint64_t virtual_start;
    uint64_t pages;
    uint64_t attributes;
};
_Static_assert(sizeof(struct smoke_descriptor) == 40, "EFI descriptor prefix");
_Static_assert(sizeof(struct smoke_handoff) == 64, "handoff record");
#endif
