#ifndef MINIX_AMD64_SMOKE_PAYLOAD_CONTRACT_H
#define MINIX_AMD64_SMOKE_PAYLOAD_CONTRACT_H
#include <stdint.h>
#include "bootstrap_memory.h"
#include "bootstrap_owned_layout.h"
#define SMOKE_MAGIC UINT64_C(0x4d494e4958534d4b)
#define SMOKE_VADDR UINT64_C(0x1000)
#define SMOKE_PAGE_SIZE UINT64_C(4096)
#define SMOKE_CODE_PAGES AMD64_BOOTSTRAP_CODE_PAGES
#define SMOKE_CODE_BYTES (SMOKE_CODE_PAGES * SMOKE_PAGE_SIZE)
#define SMOKE_MAX_FILE_SIZE UINT64_C(65536)
#define SMOKE_MAP_PAGES AMD64_BOOTSTRAP_MAP_PAGES
#define SMOKE_STACK_PAGES AMD64_BOOTSTRAP_STACK_PAGES
#define SMOKE_CPU_TABLE_PAGES AMD64_BOOTSTRAP_CPU_PAGES
#define SMOKE_TABLE_PAGES AMD64_BOOTSTRAP_TABLE_PAGES
#define SMOKE_DATA_PAGES AMD64_BOOTSTRAP_DATA_PAGES
#define SMOKE_MAP_BYTES (SMOKE_MAP_PAGES * SMOKE_PAGE_SIZE)
_Static_assert(SMOKE_MAP_BYTES == AMD64_BOOTSTRAP_MAX_MAP_BYTES, "firmware map capacity");
#define SMOKE_MEMORY_DESCRIPTOR_VERSION 1u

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

_Static_assert(sizeof(struct smoke_handoff) == 64, "handoff record");
#endif
