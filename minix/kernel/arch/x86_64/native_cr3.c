#include <stddef.h>
#include "include/native_cr3.h"
#include "include/bootstrap_paging.h"

#define CR0_REQUIRED ((UINT64_C(1)<<31) | (UINT64_C(1)<<16) | 1)
#define CR4_PAE (UINT64_C(1)<<5)
#define CR4_UNSUPPORTED ((UINT64_C(1)<<7) | (UINT64_C(1)<<12) | (UINT64_C(1)<<17))
#define EFER_REQUIRED ((UINT64_C(1)<<8) | (UINT64_C(1)<<10) | (UINT64_C(1)<<11))
#define RFLAGS_IF (UINT64_C(1)<<9)

static int
check_arena(const struct amd64_native_cr3_request *r)
{
    const uint64_t mask = AMD64_BOOTSTRAP_PAGE_SIZE - 1;
    if (!r || r->physical_bits < 32 || r->physical_bits > 52)
        return AMD64_NATIVE_CR3_INVALID;
    const uint64_t limit = UINT64_C(1) << r->physical_bits;
    if (!r->arena_base || r->arena_base >= r->arena_end ||
        r->arena_end > limit ||
        ((r->arena_base | r->arena_end | r->previous | r->next) & mask) ||
        r->previous < r->arena_base || r->previous >= r->arena_end ||
        r->next < r->arena_base || r->next >= r->arena_end)
        return AMD64_NATIVE_CR3_INVALID;
    return AMD64_NATIVE_CR3_OK;
}

int
minix_amd64_cr3_check(const struct amd64_native_cr3_request *r,
    const struct amd64_native_cr3_state *s)
{
    if (!s || check_arena(r) != AMD64_NATIVE_CR3_OK)
        return AMD64_NATIVE_CR3_INVALID;
    if ((s->cr0 & CR0_REQUIRED) != CR0_REQUIRED || !(s->cr4 & CR4_PAE) ||
        (s->cr4 & CR4_UNSUPPORTED) || (s->efer & EFER_REQUIRED) != EFER_REQUIRED ||
        (s->flags & RFLAGS_IF))
        return AMD64_NATIVE_CR3_MODE;
    if (s->cr3 != r->previous)
        return AMD64_NATIVE_CR3_STALE;
    return AMD64_NATIVE_CR3_OK;
}

/* Validate each allocator extent separately. The gap between the
 * firmware tables and the reserved VM table pool is never authorized. */
int
minix_amd64_cr3_cross_check(const struct amd64_native_cr3_request *from,
    const struct amd64_native_cr3_request *to,
    const struct amd64_native_cr3_state *s)
{
    int status = minix_amd64_cr3_check(from, s);
    if (status != AMD64_NATIVE_CR3_OK)
        return status;
    if (check_arena(to) != AMD64_NATIVE_CR3_OK ||
        from->previous != from->next || to->previous != to->next ||
        to->physical_bits != from->physical_bits ||
        (to->arena_base < from->arena_end && from->arena_base < to->arena_end))
        return AMD64_NATIVE_CR3_INVALID;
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
    int status = target ? minix_amd64_cr3_cross_check(r, target, &s) :
        minix_amd64_cr3_check(r, &s);
    if (status != AMD64_NATIVE_CR3_OK)
        return status;
    uint64_t next = target ? target->next : r->next;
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
