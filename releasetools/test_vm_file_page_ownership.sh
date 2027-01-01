#!/bin/sh
# Ordinary ownership transitions using production phys-block/COW/cache
# functions with private host memory and allocator stubs. No kernel mapping.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
typedef uint32_t u32_t;
typedef uint8_t u8_t;
typedef uint64_t phys_bytes, vir_bytes, u64_t;
#define SANITYCHECKS 1
#define CACHE_SANITY 0
#define VM_PAGE_SIZE 4096
#define MAP_NONE UINT64_MAX
#define NO_MEM UINT64_MAX
#define ABS2CLICK(x) ((x)/VM_PAGE_SIZE)
#define CLICK2ABS(x) ((x)*VM_PAGE_SIZE)
#define OK 0
#define NO_DEV 0
#define VMC_NO_INODE 0
#define VMSF_ONCE 1
#define USE(p,body) do { (void)(p); body } while (0)
#define panic(...) abort()
struct phys_region;
struct vir_region;
typedef struct mem_type { int (*ev_unreference)(struct phys_region *); } mem_type_t;
struct phys_region {
    struct phys_block *ph;
    struct vir_region *parent;
    vir_bytes offset;
    mem_type_t *memtype;
    struct phys_region *next_ph_list;
};
struct vir_region { unsigned flags; struct phys_region *page; };
C
awk '/^struct phys_block \{/ {p=1;n++} p{print} p&&/^};/{p=0} END{if(n!=1)exit 1}' "$root/minix/servers/vm/region.h" >> "$work/test.c"
awk '/^#define PBF_INCACHE/ {p=1;n++} /^typedef struct vir_region/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/region.h" >> "$work/test.c"
cat "$root/minix/servers/vm/cache.h" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static unsigned slabs, released[3];
static unsigned char frames[3][VM_PAGE_SIZE];
static int taken[3];
static void *slab_alloc(size_t n) {void *p=calloc(1,n); if(p) ++slabs; return p;}
#define SLABALLOC(x) ((x)=slab_alloc(sizeof(*(x))))
#define SLABFREE(x) do {assert(slabs && (x)); --slabs; free(x);} while (0)
static void free_mem(phys_bytes click, int pages)
{assert(pages==1 && click>0 && click<3 && taken[click]); taken[click]=0; ++released[click];}
static phys_bytes alloc_mem(int pages, u32_t flags)
{assert(pages==1 && !flags); for(unsigned i=1;i<3;i++) if(!taken[i]) {taken[i]=1; return i;} return NO_MEM;}
static u32_t vrallocflags(unsigned flags) {return flags;}
static int sys_abscopy(phys_bytes from, phys_bytes to, size_t n)
{assert(from%VM_PAGE_SIZE==0 && to%VM_PAGE_SIZE==0 && n==VM_PAGE_SIZE); memcpy(frames[ABS2CLICK(to)],frames[ABS2CLICK(from)],n); return OK;}
static void physblock_set(struct vir_region *r, vir_bytes off, struct phys_region *pr)
{assert(!off && ((pr && !r->page) || (!pr && r->page))); r->page=pr;}
static int release_mapping(struct phys_region *pr)
{assert(!pr->ph->refcount); free_mem(ABS2CLICK(pr->ph->phys),1); return OK;}
static mem_type_t mem_type_anon={release_mapping}, mapped_type={release_mapping};
static struct cached_page *cache_hash_bydev[1], *cache_hash_byino[1];
static int makehash(u32_t a,u64_t b) {(void)a;(void)b;return 0;}
static void addcache_byino(struct cached_page *p) {assert(!cache_hash_byino[0]);cache_hash_byino[0]=p;}
static void rmhash_bydev(struct cached_page *p,struct cached_page **h) {assert(*h==p);*h=NULL;}
static void rmhash_byino(struct cached_page *p,struct cached_page **h) {assert(*h==p);*h=NULL;}
static void lru_add(struct cached_page *p) {(void)p;}
static void lru_rm(struct cached_page *p) {(void)p;}
C
awk '/^struct[[:space:]]+phys_block \*pb_new\(/ {p=1;n++} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pb.c" >> "$work/test.c"
awk '/^int addcache\(/ {p=1;n++} /^int cache_freepages\(/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/cache.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void unmap(struct vir_region *r)
{
    struct phys_region *pr=r->page;
    pb_unreferenced(r,pr,1);
    SLABFREE(pr);
}
int main(void)
{
    for (unsigned round=0; round<32; ++round) {
        struct vir_region a={0}, b={0};
        phys_bytes click=alloc_mem(1,0);
        assert(click==1);
        memset(frames[1],0x41,VM_PAGE_SIZE);
        struct phys_block *file=pb_new(CLICK2ABS(click));
        assert(file && pb_reference(file,0,&a,&mapped_type));
        assert(pb_exclusive_mapping(a.page));
        assert(addcache(1,0,1,0,0,file)==OK);
        assert(!pb_exclusive_mapping(a.page) && !pb_cache_only(file));
        assert(pb_reference(file,0,&b,&mapped_type));
        /* Both regions count as mappings, and cache owns one more ref.
         * Repeated observations of either mapping must remain unchanged. */
        assert(pb_mapping_refs_match(file,2));
        assert(pb_mapping_refs_match(a.page->ph,2));
        assert(pb_mapping_refs_match(b.page->ph,2));
        assert(!pb_exclusive_mapping(a.page) && !pb_exclusive_mapping(b.page));
        assert(mem_cow(&b,b.page,MAP_NONE,MAP_NONE)==OK);
        assert(b.page->memtype==&mem_type_anon && pb_exclusive_mapping(b.page));
        assert(b.page->ph!=file && pb_mapping_refs_match(file,1));
        assert(!memcmp(frames[1],frames[2],VM_PAGE_SIZE));
        frames[2][0]=0x42;
        assert(frames[1][0]==0x41);
        struct cached_page *cp=cache_hash_bydev[0];
        if(round%2) {
            rmcache(cp); /* cache can release before the last mapping */
            assert(pb_exclusive_mapping(a.page));
            assert(taken[1]);
            unmap(&a);
        } else {
            unmap(&a); /* last map can release before the cache */
            assert(pb_cache_only(file) && taken[1]);
            rmcache(cp);
        }
        assert(!taken[1] && taken[2]);
        unmap(&b);
        assert(!taken[2] && slabs==0 && !cache_hash_bydev[0] && !cache_hash_byino[0]);
        assert(released[1]==round+1 && released[2]==round+1);
    }
    puts("PASS: ordinary file cache mapping/COW/reference retirement (32 lifecycles)");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=c17 -Wall -Wextra -Werror -O2 $flags "$work/test.c" -o "$work/test"
    "$work/test"
done
