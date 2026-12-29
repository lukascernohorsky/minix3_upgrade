#ifndef MINIX_AMD64_NATIVE_USER_RETURN_H
#define MINIX_AMD64_NATIVE_USER_RETURN_H

#include "proc_layout.h"
#include "native_cpu_tables.h"

/* A hardware interrupt can save RF even when it was clear on entry
 * to user mode. Require IF and bit 1, allow only ordinary user flags
 * (including RF), and reject IOPL, NT, VM, VIF, VIP and reserved bits. */
static inline int
amd64_user_flags_valid(uint64_t flags)
{
    return (flags & UINT64_C(0x202))==UINT64_C(0x202) &&
        !(flags & ~UINT64_C(0x250fd7));
}

/* Architectural preconditions for a 4-level, non-PCID user IRETQ.
 * The caller still owns scheduler locking, process table lookup, page
 * mappings, GS state and the actual IRET fault handling. This helper
 * never modifies or returns to a process. */
enum amd64_user_return_status {
    AMD64_USER_RETURN_OK=0,
    AMD64_USER_RETURN_PROCESS=-1,
    AMD64_USER_RETURN_FRAME=-2,
    AMD64_USER_RETURN_ENDPOINT=-3,
    AMD64_USER_RETURN_BLOCKED=-4,
    AMD64_USER_RETURN_SELECTOR=-5,
    AMD64_USER_RETURN_FLAGS=-6,
    AMD64_USER_RETURN_ADDRESS=-7,
    AMD64_USER_RETURN_CR3=-8
};
int minix_amd64_user_return_shape(const struct proc *,
    const struct stackframe_s *, endpoint_t);

#endif
