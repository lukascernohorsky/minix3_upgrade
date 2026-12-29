#ifndef MINIX_AMD64_NATIVE_ROOT_POOL_H
#define MINIX_AMD64_NATIVE_ROOT_POOL_H

#include <stddef.h>

/* Internal reservation bookkeeping only. Offsets are accepted only from
 * the kernel's already validated, detached and zeroed dynamic roots. The
 * caller commits reuse only after successful root publication. */
struct amd64_native_root_pool {
    size_t *offsets;
    size_t count, capacity;
};

static inline int
amd64_native_root_pool_can_add(const struct amd64_native_root_pool *p,
    const size_t *offsets, size_t count)
{
    if (!p || !p->offsets || !offsets || !count ||
        p->count>p->capacity || count>p->capacity-p->count) return 0;
    for (size_t i=0;i<count;++i) {
        if (!offsets[i]) return 0;
        for (size_t j=0;j<p->count;++j)
            if (p->offsets[j]==offsets[i]) return 0;
        for (size_t j=0;j<i;++j)
            if (offsets[j]==offsets[i]) return 0;
    }
    return 1;
}

static inline int
amd64_native_root_pool_add(struct amd64_native_root_pool *p,
    const size_t *offsets, size_t count)
{
    if (!amd64_native_root_pool_can_add(p,offsets,count)) return 0;
    for (size_t i=0;i<count;++i) p->offsets[p->count++]=offsets[i];
    return 1;
}

static inline int
amd64_native_root_pool_peek(const struct amd64_native_root_pool *p,
    size_t *offset)
{
    if (!p || !p->offsets || !offset || !p->count ||
        p->count>p->capacity || !p->offsets[p->count-1]) return 0;
    *offset=p->offsets[p->count-1];
    return 1;
}

static inline int
amd64_native_root_pool_take(struct amd64_native_root_pool *p, size_t offset)
{
    size_t candidate;
    if (!amd64_native_root_pool_peek(p,&candidate) || candidate!=offset) return 0;
    p->offsets[--p->count]=0;
    return 1;
}
#endif
