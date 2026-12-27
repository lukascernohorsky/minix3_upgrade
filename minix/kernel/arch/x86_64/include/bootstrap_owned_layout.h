#ifndef MINIX_AMD64_BOOTSTRAP_OWNED_LAYOUT_H
#define MINIX_AMD64_BOOTSTRAP_OWNED_LAYOUT_H

#include <stdint.h>
#include "bootstrap_paging.h"

/* Fixed reserved-page layout used by the experimental native bootstrap.
 * These are not allocations or a production kernel VM policy. */
#define AMD64_BOOTSTRAP_MAP_PAGES UINT64_C(16)
#define AMD64_BOOTSTRAP_STACK_PAGES UINT64_C(4)
#define AMD64_BOOTSTRAP_CPU_PAGES UINT64_C(2)
#define AMD64_BOOTSTRAP_TABLE_PAGES UINT64_C(32)
#ifdef MINIX_BOOT_PAIR
#define AMD64_BOOTSTRAP_USER_PAGES UINT64_C(6)
#ifdef MINIX_BOOT_CORE
/* 8 RX pages followed by zeroed supervisor RW/NX process storage. */
#define AMD64_BOOTSTRAP_CODE_PAGES UINT64_C(128)
#define AMD64_CORE_RX_PAGES UINT64_C(8)
#else
#define AMD64_BOOTSTRAP_CODE_PAGES UINT64_C(4)
#endif
#elif defined(MINIX_NATIVE_USER_SMOKE)
#define AMD64_BOOTSTRAP_USER_PAGES UINT64_C(3)
#define AMD64_BOOTSTRAP_CODE_PAGES UINT64_C(2)
#else
#define AMD64_BOOTSTRAP_USER_PAGES UINT64_C(0)
#define AMD64_BOOTSTRAP_CODE_PAGES UINT64_C(1)
#endif
#define AMD64_BOOTSTRAP_DATA_PAGES (1 + AMD64_BOOTSTRAP_MAP_PAGES + \
    AMD64_BOOTSTRAP_STACK_PAGES + AMD64_BOOTSTRAP_CPU_PAGES + AMD64_BOOTSTRAP_TABLE_PAGES + AMD64_BOOTSTRAP_USER_PAGES)

struct amd64_bootstrap_owned_layout {
    uint64_t map_base;
    uint64_t stack_base;
    uint64_t cpu_base;
    uint64_t table_base;
    uint64_t data_end;
};

/* Plan metadata for the two already-owned allocations. */
int amd64_bootstrap_owned_layout(uint64_t code, uint64_t data,
    struct amd64_bootstrap_owned_layout *layout);

#endif
