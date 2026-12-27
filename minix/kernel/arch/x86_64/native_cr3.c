#include <stddef.h>
#include "include/native_cr3.h"
#include "include/bootstrap_paging.h"

#define CR0_REQUIRED ((UINT64_C(1)<<31) | (UINT64_C(1)<<16) | 1)
#define CR4_PAE (UINT64_C(1)<<5)
#define CR4_UNSUPPORTED ((UINT64_C(1)<<7) | (UINT64_C(1)<<12) | (UINT64_C(1)<<17))
#define EFER_REQUIRED ((UINT64_C(1)<<8) | (UINT64_C(1)<<10) | (UINT64_C(1)<<11))
#define RFLAGS_IF (UINT64_C(1)<<9)

int
minix_amd64_cr3_check(const struct amd64_native_cr3_request *r,
    const struct amd64_native_cr3_state *s)
{
    const uint64_t mask = AMD64_BOOTSTRAP_PAGE_SIZE - 1;
    if (!r || !s || r->physical_bits < 32 || r->physical_bits > 52)
        return AMD64_NATIVE_CR3_INVALID;
    const uint64_t limit = UINT64_C(1) << r->physical_bits;
    if (!r->arena_base || r->arena_base >= r->arena_end ||
        r->arena_end > limit ||
        ((r->arena_base | r->arena_end | r->previous | r->next) & mask) ||
        r->previous < r->arena_base || r->previous >= r->arena_end ||
        r->next < r->arena_base || r->next >= r->arena_end)
        return AMD64_NATIVE_CR3_INVALID;
    if ((s->cr0 & CR0_REQUIRED) != CR0_REQUIRED || !(s->cr4 & CR4_PAE) ||
        (s->cr4 & CR4_UNSUPPORTED) || (s->efer & EFER_REQUIRED) != EFER_REQUIRED ||
        (s->flags & RFLAGS_IF))
        return AMD64_NATIVE_CR3_MODE;
    if (s->cr3 != r->previous)
        return AMD64_NATIVE_CR3_STALE;
    return AMD64_NATIVE_CR3_OK;
}

static int
switch_root(const struct amd64_native_cr3_request *r,
    const struct amd64_native_cr3_request *target)
{
    struct amd64_native_cr3_state s;
    uint32_t lo, hi;
    /* All privileged operations require a native kernel context. Read
     * IF before touching the control registers; never disable it on behalf
     * of an unsynchronized caller. */
    __asm__ volatile("pushfq; popq %0" : "=r"(s.flags) :: "memory");
    if (s.flags & RFLAGS_IF)
        return AMD64_NATIVE_CR3_MODE;
    __asm__ volatile("mov %%cr0,%0" : "=r"(s.cr0));
    __asm__ volatile("mov %%cr3,%0" : "=r"(s.cr3));
    __asm__ volatile("mov %%cr4,%0" : "=r"(s.cr4));
    __asm__ volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(0xc0000080u));
    s.efer = ((uint64_t)hi << 32) | lo;
    int status = minix_amd64_cr3_check(r, &s);
    if (status != AMD64_NATIVE_CR3_OK)
        return status;
    uint64_t next = r->next;
    if (target) {
        /* Validate each allocator extent separately. Never authorize the
         * gap between firmware tables and the reserved VM table pool. */
        if (r->previous != r->next || target->previous != target->next ||
            target->physical_bits != r->physical_bits ||
            (target->arena_base < r->arena_end && r->arena_base < target->arena_end))
            return AMD64_NATIVE_CR3_INVALID;
        s.cr3 = target->previous;
        status = minix_amd64_cr3_check(target, &s);
        if (status != AMD64_NATIVE_CR3_OK)
            return status;
        next = target->next;
    }
    /* PGE/PCIDE were rejected. A CR3 reload therefore flushes local
     * translations, even for the same root. No SMP claim. */
    __asm__ volatile("mov %0,%%cr3" :: "r"(next) : "memory");
    return AMD64_NATIVE_CR3_OK;
}

int
minix_amd64_cr3_switch(const struct amd64_native_cr3_request *r)
{
    return switch_root(r, NULL);
}

int
minix_amd64_cr3_cross(const struct amd64_native_cr3_request *from,
    const struct amd64_native_cr3_request *to)
{
    if (!from || !to) return AMD64_NATIVE_CR3_INVALID;
    return switch_root(from, to);
}
