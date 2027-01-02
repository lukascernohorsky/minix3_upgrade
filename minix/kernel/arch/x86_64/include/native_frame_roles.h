/* Independent VM-managed cache pins, exclusive active mappings and
 * counted read-only cache aliases.
 * These helpers maintain kernel-owned bookkeeping, not map authority.
 * The callers must validate the source root, VA and physical frame first. */
#ifndef _MINIX_AMD64_NATIVE_FRAME_ROLES_H
#define _MINIX_AMD64_NATIVE_FRAME_ROLES_H
#include <stddef.h>
#include <stdint.h>
struct amd64_native_frame_roles {
    unsigned char *mapped, *cache;
    uint64_t pages;
    uint16_t *readers; /* independent live read-only leaves */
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
static inline unsigned
amd64_frame_readers(const struct amd64_native_frame_roles *r,uint64_t p)
{
    return p<r->pages && r->readers ? r->readers[p] : 0;
}
static inline int
amd64_frame_available(const struct amd64_native_frame_roles *r,uint64_t p)
{
    return p<r->pages && !amd64_frame_mapped(r,p) && !amd64_frame_cached(r,p) &&
        !amd64_frame_readers(r,p);
}
static inline int
amd64_frame_cache_only(const struct amd64_native_frame_roles *r,uint64_t p)
{
    return amd64_frame_cached(r,p) && !amd64_frame_mapped(r,p) &&
        !amd64_frame_readers(r,p);
}
/* An independent cache pin can retain a frame after the filesystem
 * detaches its one writable leaf. This state is distinct from cache-only:
 * the already admitted read-only aliases retain their live counts. */
static inline int
amd64_frame_cache_with_readers(const struct amd64_native_frame_roles *r,uint64_t p)
{
    return amd64_frame_cached(r,p) && !amd64_frame_mapped(r,p) &&
        amd64_frame_readers(r,p)>0;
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
/* Only a pinned filesystem cache page can acquire a new read-only alias.
 * A retired cache pin does not release already-published leaf references. */
static inline int
amd64_frame_can_share(const struct amd64_native_frame_roles *r,uint64_t p)
{
    return r->readers && amd64_frame_cached(r,p) &&
        amd64_frame_readers(r,p)<UINT16_MAX;
}
static inline int
amd64_frame_share(struct amd64_native_frame_roles *r,uint64_t p)
{
    if (!amd64_frame_can_share(r,p)) return 0;
    ++r->readers[p];
    return 1;
}
static inline int
amd64_frame_unshare(struct amd64_native_frame_roles *r,uint64_t p)
{
    if (!amd64_frame_readers(r,p)) return 0;
    --r->readers[p];
    return 1;
}
#endif
