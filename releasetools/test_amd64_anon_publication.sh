#!/bin/sh
# Actual ordinary anonymous allocation/fault and region publication bodies.
# The local fixture has one independent physical frame and one inert leaf.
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
#define OK 0
#define SUSPEND (-100)
#define MAP_PF_PUBLISHED (-10001)
#define VM_PAGE_SIZE UINT64_C(4096)
#define MAP_NONE UINT64_MAX
#define NO_MEM UINT64_MAX
#define CLICK2ABS(x) ((x)*VM_PAGE_SIZE)
#define PT64_VM_SEALED 2
#define VR_ANON 0x100
#define VR_WRITABLE 0x001
#define VR_BOOT_GUARD 0x800
#define SANITYCHECK(...) do {} while(0)
#define SANITYCHECKS 0
#define panic(...) abort()
typedef uint64_t phys_bytes,vir_bytes;
typedef uint32_t u32_t;
struct vmproc;
struct vir_region;
struct phys_region;
typedef void (*vfs_callback_t)(void);
typedef struct mem_type {
    int (*writable)(struct phys_region *);
    int (*ev_pagefault)(struct vmproc *,struct vir_region *,struct phys_region *,
        int,vfs_callback_t,void *,int,int *);
} mem_type_t;
struct phys_block {
    struct phys_region *firstregion;
    unsigned flags;
    phys_bytes phys;
    u32_t refcount;
};
struct phys_region {
    struct phys_block *ph;
    struct vir_region *parent;
    vir_bytes offset;
    mem_type_t *memtype;
    struct phys_region *next_ph_list;
};
struct vmproc {struct {int state;} vm_pt;};
struct vir_region {
    struct vmproc *parent;
    vir_bytes vaddr,length;
    unsigned flags,remaps;
    mem_type_t *def_memtype;
    struct phys_region *slot;
};
static struct vmproc process={{PT64_VM_SEALED}};
static struct vir_region region;
static mem_type_t mem_type_anon,mem_type_mappedfile;
static unsigned metadata,attempts,allocated,released,publishes;
static int frame,leaf,fail_alloc,fail_publish;
static void *meta_alloc(size_t bytes)
{void *p=calloc(1,bytes);assert(p);++metadata;return p;}
static void meta_free(void *p){assert(p&&metadata);--metadata;free(p);}
#define SLABFREE(p) meta_free(p)
static struct phys_region *physblock_get(struct vir_region *r,vir_bytes off)
{assert(r==&region&&!off);return r->slot;}
static struct phys_block *pb_new(phys_bytes pa)
{struct phys_block *pb=meta_alloc(sizeof(*pb));pb->phys=pa;return pb;}
static void pb_free(struct phys_block *pb)
{assert(pb->phys==MAP_NONE&&!pb->refcount);meta_free(pb);}
static struct phys_region *pb_reference(struct phys_block *pb,vir_bytes off,
    struct vir_region *r,mem_type_t *mt)
{
    assert(!off&&r==&region&&!r->slot&&!pb->refcount);
    struct phys_region *pr=meta_alloc(sizeof(*pr));
    pr->ph=pb;pr->parent=r;pr->offset=off;pr->memtype=mt;
    pb->firstregion=pr;pb->refcount=1;r->slot=pr;return pr;
}
static void pb_unreferenced(struct vir_region *r,struct phys_region *pr,int rm)
{
    assert(r==&region&&r->slot==pr&&rm&&pr->ph->refcount==1&&!leaf);
    if(pr->ph->phys!=MAP_NONE) {
        assert(frame&&pr->ph->phys==2*VM_PAGE_SIZE);
        frame=0;++released;
    }
    meta_free(pr->ph);pr->ph=NULL;r->slot=NULL;
}
static u32_t vrallocflags(unsigned flags){assert(flags==(VR_ANON|VR_WRITABLE));return 0;}
static phys_bytes alloc_mem(int pages,u32_t flags)
{
    assert(pages==1&&!flags);++attempts;
    if(fail_alloc)return NO_MEM;
    assert(!frame);frame=1;++allocated;return 2;
}
static int mem_cow(struct vir_region *r,struct phys_region *pr,phys_bytes c,phys_bytes p,unsigned clearend)
{(void)r;(void)pr;(void)c;(void)p;(void)clearend;assert(0);return EFAULT;}
static int pt_checkrange(void *pt,vir_bytes va,size_t n,int wr)
{
    assert(pt==&process.vm_pt&&va==region.vaddr&&n==VM_PAGE_SIZE&&(wr==0||wr==1));
    return leaf?OK:EFAULT;
}
static int map_ph_writept(struct vmproc *vmp,struct vir_region *r,struct phys_region *pr)
{
    assert(vmp==&process&&r==&region&&pr==r->slot&&frame&&!leaf);
    ++publishes;
    if(fail_publish)return ENOMEM;
    leaf=1;return OK;
}
C
awk '/^#define PBF_INCACHE/{p=1} /^typedef struct vir_region/{p=0} p{print}' \
    "$root/minix/servers/vm/region.h" >> "$work/test.c"
awk '/^static int anon_pagefault\(struct vmproc/{n++;if(n==2)p=1} p{print} p&&/^}/{exit} END{if(n!=2)exit 1}' \
    "$root/minix/servers/vm/mem_anon.c" >> "$work/test.c"
awk '/^static int anon_writable\(struct phys_region \*pr\)$/{p=1} p{print} p&&/^}/{exit}' \
    "$root/minix/servers/vm/mem_anon.c" >> "$work/test.c"
awk '/^int map_pf\(struct vmproc/{p=1} p{print} p&&/^}/{exit}' \
    "$root/minix/servers/vm/region.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void unmap(void)
{
    struct phys_region *pr=region.slot;
    assert(pr&&leaf&&frame);
    leaf=0;pb_unreferenced(&region,pr,1);SLABFREE(pr);
}
int main(void)
{
    mem_type_anon=(mem_type_t){anon_writable,anon_pagefault};
    region=(struct vir_region){&process,UINT64_C(0x52000000),VM_PAGE_SIZE,
        VR_ANON|VR_WRITABLE,0,&mem_type_anon,NULL};
    for(unsigned i=0;i<32;i++) {
        int io=0;
        unsigned a=attempts,p=publishes;
        assert(map_pf(&process,&region,0,0,NULL,NULL,0,&io)==OK);
        assert(frame&&leaf&&metadata==2&&attempts==a+1&&publishes==p+1);
        assert(map_pf(&process,&region,123,0,NULL,NULL,0,&io)==OK);
        assert(map_pf(&process,&region,123,1,NULL,NULL,0,&io)==OK);
        /* The common anonymous allocator also does not allocate unused
         * frames when a non-COW resident read already has backing. */
        assert(anon_pagefault(&process,&region,region.slot,0,NULL,NULL,0,&io)==OK);
        assert(attempts==a+1&&publishes==p+1&&frame&&leaf);
        unmap();assert(!region.slot&&!metadata&&!frame&&!leaf);

        fail_alloc=1;
        assert(map_pf(&process,&region,123,1,NULL,NULL,0,&io)==ENOMEM);
        assert(!region.slot&&!metadata&&!frame&&!leaf);
        fail_alloc=0;fail_publish=1;
        assert(map_pf(&process,&region,123,1,NULL,NULL,0,&io)==ENOMEM);
        assert(!region.slot&&!metadata&&!frame&&!leaf);
        fail_publish=0;
        assert(map_pf(&process,&region,123,1,NULL,NULL,0,&io)==OK);
        unmap();assert(!region.slot&&!metadata&&!frame&&!leaf);
        assert(allocated==released&&allocated==3*(i+1));
    }
    puts("PASS: native anonymous publication rollback, resident lookup without allocation, ordinary allocation failure and retry (32 cycles)");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=c17 -Wall -Wextra -Werror -Wno-unused-parameter -O2 $flags "$work/test.c" -o "$work/test"
    "$work/test"
done
