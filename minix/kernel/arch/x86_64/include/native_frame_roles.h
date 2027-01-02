/* Independent VM-managed cache pins and exclusive active mappings.
 * These helpers maintain kernel-owned bookkeeping, not map authority.
 * The callers must validate the source root, VA and physical frame first. */
#ifndef _MINIX_AMD64_NATIVE_FRAME_ROLES_H
#define _MINIX_AMD64_NATIVE_FRAME_ROLES_H
#include <stddef.h>
#include <stdint.h>
struct amd64_native_frame_roles {
    unsigned char *mapped, *cache;
    uint64_t pages;
};
static inline int
amd64_frame_mapped(const struct amd64_native_frame_roles *r,uint64_t p)
{
    return p<r->pages && !!(r->mapped[p/8]&(1u<<(p%8)));
}
static inline int
amd64_frame_cached(const struct amd64_native_frame_roles *r,uint64_t p)
{
    return p<r->pages && !!(r->cache[p/8]&(1u<<(p%8)));
}
static inline int
amd64_frame_available(const struct amd64_native_frame_roles *r,uint64_t p)
{
    return p<r->pages && !amd64_frame_mapped(r,p) && !amd64_frame_cached(r,p);
}
static inline int
amd64_frame_cache_only(const struct amd64_native_frame_roles *r,uint64_t p)
{
    return amd64_frame_cached(r,p) && !amd64_frame_mapped(r,p);
}
static inline int
amd64_frame_pin(struct amd64_native_frame_roles *r,uint64_t p)
{
    if (!amd64_frame_mapped(r,p) || amd64_frame_cached(r,p)) return 0;
    r->cache[p/8]|=(unsigned char)(1u<<(p%8));
    return 1;
}
static inline int
amd64_frame_unpin(struct amd64_native_frame_roles *r,uint64_t p)
{
    if (!amd64_frame_cached(r,p)) return 0;
    r->cache[p/8]&=(unsigned char)~(1u<<(p%8));
    return 1;
}
#endif
