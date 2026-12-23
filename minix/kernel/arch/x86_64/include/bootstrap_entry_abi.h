#ifndef MINIX_AMD64_BOOTSTRAP_ENTRY_ABI_H
#define MINIX_AMD64_BOOTSTRAP_ENTRY_ABI_H

#include <stdint.h>

/* Initial native SysV call boundary for the experimental bootstrap. */
#define AMD64_BOOTSTRAP_RFLAGS_FIXED UINT64_C(0x2)
#define AMD64_BOOTSTRAP_RFLAGS_IF UINT64_C(0x200)
#define AMD64_BOOTSTRAP_RFLAGS_DF UINT64_C(0x400)

static inline int
amd64_bootstrap_entry_valid(uint64_t sp, uint64_t flags, uint64_t stack_base,
    uint64_t stack_bytes)
{
    /* The incoming call has pushed an eight-byte return address. The
     * stack must remain wholly inside the reserved allocation. */
    return stack_bytes >= 8 && stack_base <= UINT64_MAX - stack_bytes &&
        sp >= stack_base && sp - stack_base <= stack_bytes - 8 &&
        (sp & 15u) == 8u && (flags & AMD64_BOOTSTRAP_RFLAGS_FIXED) != 0 &&
        (flags & (AMD64_BOOTSTRAP_RFLAGS_IF | AMD64_BOOTSTRAP_RFLAGS_DF)) == 0;
}
#endif
