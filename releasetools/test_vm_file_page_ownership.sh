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
#define NONE (-1)
#define MAP_PF_PUBLISHED (-10001)
#define SUSPEND (-100)
#define PT64_VM_SEALED 2
#define VR_ANON 0x100
#define VR_WRITABLE 0x001
#define VR_BOOT_GUARD 0x800
#define SANITYCHECK(...) do {} while(0)
#define NO_DEV 0
#define VMC_NO_INODE 0
#define VMSF_ONCE 1
#define USE(p,body) do { (void)(p); body } while (0)
#define panic(...) abort()
struct phys_region;
struct vir_region;
struct vmproc;
typedef void (*vfs_callback_t)(void);
typedef struct mem_type {
    int (*ev_unreference)(struct phys_region *);
    int (*writable)(struct phys_region *);
    int (*ev_pagefault)(struct vmproc *,struct vir_region *,struct phys_region *,
        int,vfs_callback_t,void *,int,int *);
} mem_type_t;
struct phys_region {
    struct phys_block *ph;
    struct vir_region *parent;
    vir_bytes offset;
    mem_type_t *memtype;
    struct phys_region *next_ph_list;
    int written;
};
struct vmproc { struct {int state;} vm_pt; };
static struct vmproc process;
struct vir_region {
    unsigned flags; struct phys_region *page; struct vmproc *parent;
    phys_bytes leaf; vir_bytes vaddr,length; mem_type_t *def_memtype;
};
C
awk '/^struct phys_block \{/ {p=1;n++} p{print} p&&/^};/{p=0} END{if(n!=1)exit 1}' "$root/minix/servers/vm/region.h" >> "$work/test.c"
awk '/^#define PBF_INCACHE/ {p=1;n++} /^typedef struct vir_region/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/region.h" >> "$work/test.c"
cat "$root/minix/servers/vm/cache.h" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static unsigned slabs, released[3], publishes;
static int fail_alloc,fail_slab,fail_stage,fail_copy,fail_clear,fail_publish;
static unsigned slab_calls;
static unsigned char frames[3][VM_PAGE_SIZE];
static int taken[3];
static void *slab_alloc(size_t n) {if(fail_slab || (fail_stage && ++slab_calls==2))return NULL;void *p=calloc(1,n); if(p) ++slabs; return p;}
#define SLABALLOC(x) ((x)=slab_alloc(sizeof(*(x))))
#define SLABFREE(x) do {assert(slabs && (x)); --slabs; free(x);} while (0)
static void free_mem(phys_bytes click, int pages)
{assert(pages==1 && click>0 && click<3 && taken[click]); taken[click]=0; ++released[click];}
static phys_bytes alloc_mem(int pages, u32_t flags)
{assert(pages==1 && !flags); if(fail_alloc)return NO_MEM; for(unsigned i=1;i<3;i++) if(!taken[i]) {taken[i]=1; return i;} return NO_MEM;}
static u32_t vrallocflags(unsigned flags) {return flags & ~VR_WRITABLE;}
static int sys_abscopy(phys_bytes from, phys_bytes to, size_t n)
{assert(from%VM_PAGE_SIZE==0 && to%VM_PAGE_SIZE==0 && n==VM_PAGE_SIZE); if(fail_copy)return EIO; memcpy(frames[ABS2CLICK(to)],frames[ABS2CLICK(from)],n); return OK;}
static int sys_memset(int ep,int val,phys_bytes pa,size_t n)
{assert(ep==NONE && !val && pa/VM_PAGE_SIZE==2 &&
    pa%VM_PAGE_SIZE+n==VM_PAGE_SIZE);if(fail_clear)return EIO;
    memset(frames[2]+pa%VM_PAGE_SIZE,0,n);return OK;}
static int map_ph_writept(struct vmproc *p,struct vir_region *r,struct phys_region *candidate)
{
    assert(p==&process && r->page!=candidate && r->page->ph!=candidate->ph);
    assert(r->page->ph->phys==r->leaf && taken[1] && taken[2]);
    assert(candidate->ph->refcount==1 && candidate->ph->firstregion==candidate);
    if(fail_publish)return ENOMEM;
    r->leaf=candidate->ph->phys;candidate->written=1;++publishes;return OK;
}
static void physblock_set(struct vir_region *r, vir_bytes off, struct phys_region *pr)
{assert(!off && ((pr && !r->page) || (!pr && r->page))); r->page=pr;}
static int release_mapping(struct phys_region *pr)
{assert(!pr->ph->refcount); if(pr->ph->phys!=MAP_NONE)free_mem(ABS2CLICK(pr->ph->phys),1); return OK;}
static struct phys_region *physblock_get(struct vir_region *r,vir_bytes off)
{assert(!off);return r->page;}
static struct vir_region *active_region;
static int pt_checkrange(void *pt,vir_bytes va,size_t n,int wr)
{
    assert(pt==&process.vm_pt && va==active_region->vaddr && n==VM_PAGE_SIZE);
    assert(wr==0 || wr==1);
    return active_region->leaf && (!wr || active_region->page->memtype!=active_region->def_memtype) ? OK : EFAULT;
}
static int anon_writable(struct phys_region *pr){return pr->ph->phys!=MAP_NONE && pr->ph->refcount==1;}
static int mapped_writable(struct phys_region *pr){(void)pr;return 0;}
static int fail_source_fault(struct vmproc *p,struct vir_region *r,struct phys_region *pr,
    int w,vfs_callback_t cb,void *s,int n,int *io)
{(void)p;(void)r;(void)pr;(void)w;(void)cb;(void)s;(void)n;(void)io;return ENOMEM;}
static int shared_pagefault(struct vmproc *,struct vir_region *,struct phys_region *,int,vfs_callback_t,void *,int,int *);
static struct vir_region *source_region;
static int getsrc(struct vir_region *r,struct vmproc **p,struct vir_region **src)
{assert(r==active_region);*p=&process;*src=source_region;return OK;}
static int mapped_fault(struct vmproc *,struct vir_region *,struct phys_region *,int,vfs_callback_t,void *,int,int *);
static mem_type_t mem_type_anon={release_mapping,anon_writable,fail_source_fault},
    mem_type_mappedfile={release_mapping,mapped_writable,mapped_fault},
    mem_type_shared={release_mapping,mapped_writable,shared_pagefault};
static struct cached_page *cache_hash_bydev[1], *cache_hash_byino[1];
static int makehash(u32_t a,u64_t b) {(void)a;(void)b;return 0;}
static void addcache_byino(struct cached_page *p) {assert(!cache_hash_byino[0]);cache_hash_byino[0]=p;}
static void rmhash_bydev(struct cached_page *p,struct cached_page **h) {assert(*h==p);*h=NULL;}
static void rmhash_byino(struct cached_page *p,struct cached_page **h) {assert(*h==p);*h=NULL;}
static void lru_add(struct cached_page *p) {(void)p;}
static void lru_rm(struct cached_page *p) {(void)p;}
/* The ordinary addcache wrapper now uses the common publication body.
 * The separate canonical replacement fixture executes its replace path. */
void rmcache(struct cached_page *);
static struct cached_page *find_cached_page_bydev(dev_t dev,u64_t off,
    ino_t ino,u64_t ino_off,int touch)
{
    (void)ino;(void)ino_off;(void)touch;
    struct cached_page *p=cache_hash_bydev[0];
    return p && p->dev==dev && p->dev_offset==off ? p : NULL;
}
C
awk '/^struct[[:space:]]+phys_block \*pb_new\(/ {p=1;n++} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pb.c" >> "$work/test.c"
awk '/^int map_pf\(struct vmproc/{p=1} p{print} p&&/^}/{exit}' "$root/minix/servers/vm/region.c" >> "$work/test.c"
awk '/^static int shared_pagefault\(struct vmproc/{n++;if(n==2)p=1} p{print} p&&/^}/{exit} END{if(n!=2)exit 1}' "$root/minix/servers/vm/mem_shared.c" >> "$work/test.c"
awk '/^int cache_has_file_refs\(/ {p=1;n++} /^int cache_freepages\(/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/cache.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static int mapped_fault(struct vmproc *vmp,struct vir_region *r,
    struct phys_region *pr,int write,vfs_callback_t cb,void *state,int len,int *io)
{
    (void)vmp;(void)cb;(void)state;(void)len;(void)io;
    assert(write);
    return mem_cow(r,pr,MAP_NONE,MAP_NONE,17);
}
static void unmap(struct vir_region *r)
{
    struct phys_region *pr=r->page;
    r->leaf=0;
    pb_unreferenced(r,pr,1);
    SLABFREE(pr);
}
int main(void)
{
    for (unsigned round=0; round<32; ++round) {
        struct vir_region a={.parent=&process}, b={.parent=&process,
            .flags=VR_WRITABLE,.vaddr=0x50000000,.length=VM_PAGE_SIZE,
            .def_memtype=&mem_type_mappedfile};
        int io=0;
        active_region=&b;
        phys_bytes click=alloc_mem(1,0);
        assert(click==1);
        memset(frames[1],0x41,VM_PAGE_SIZE);
        struct phys_block *file=pb_new(CLICK2ABS(click));
        assert(file && pb_reference(file,0,&a,&mem_type_mappedfile));
        assert(pb_exclusive_mapping(a.page));
        assert(addcache(1,0,1,0,0,file)==OK);
        assert(!pb_exclusive_mapping(a.page) && !pb_cache_only(file));
        assert(pb_reference(file,0,&b,&mem_type_mappedfile));
        /* Both regions count as mappings, and cache owns one more ref.
         * Repeated observations of either mapping must remain unchanged. */
        assert(pb_mapping_refs_match(file,2));
        assert(pb_mapping_refs_match(a.page->ph,2));
        assert(pb_mapping_refs_match(b.page->ph,2));
        assert(!pb_exclusive_mapping(a.page) && !pb_exclusive_mapping(b.page));
        a.leaf=b.leaf=file->phys;
        unsigned old_slabs=slabs, old_publishes=publishes, old_released=released[2];
        int *failures[]={&fail_alloc,&fail_slab,&fail_stage,&fail_copy,&fail_clear,&fail_publish};
        int errors[]={ENOMEM,ENOMEM,ENOMEM,EIO,EIO,ENOMEM};
        for(unsigned j=0;j<sizeof(failures)/sizeof(*failures);j++) {
            slab_calls=0;
            *failures[j]=1;
            assert(map_pf(&process,&b,0,1,NULL,NULL,0,&io)==errors[j]);
            *failures[j]=0;
            assert(b.page->ph==file && b.page->memtype==&mem_type_mappedfile &&
                b.leaf==file->phys && pb_mapping_refs_match(file,2));
            assert(slabs==old_slabs && publishes==old_publishes && taken[1] && !taken[2]);
        }
        assert(released[2]==old_released+5);
        assert(map_pf(&process,&b,0,1,NULL,NULL,0,&io)==OK);
        assert(b.page->memtype==&mem_type_anon && pb_exclusive_mapping(b.page) && b.page->written);
        assert(b.page->ph!=file && pb_mapping_refs_match(file,1) && b.leaf==b.page->ph->phys);
        assert(!memcmp(frames[1],frames[2],VM_PAGE_SIZE-17));
        for(unsigned j=VM_PAGE_SIZE-17;j<VM_PAGE_SIZE;j++) assert(frames[1][j]==0x41 && !frames[2][j]);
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
        assert(released[1]==round+1 && released[2]==6*(round+1));
    }
    for(unsigned round=0;round<32;round++) {
        struct vir_region src={.parent=&process,.flags=VR_WRITABLE,
            .vaddr=0x60000000,.length=VM_PAGE_SIZE,.def_memtype=&mem_type_anon},
            dst={.parent=&process,.flags=VR_WRITABLE,.vaddr=0x50000000,
            .length=VM_PAGE_SIZE,.def_memtype=&mem_type_shared};
        int io=0;
        active_region=&dst;source_region=&src;
        if(round%2) assert(pb_reference(pb_new(MAP_NONE),0,&src,&mem_type_anon));
        assert(map_pf(&process,&dst,0,1,NULL,NULL,0,&io)==ENOMEM);
        assert(!src.page&&!dst.page&&!slabs&&!taken[1]&&!taken[2]);
    }
    puts("PASS: ordinary file cache mapping/transactional COW/reference retirement (32 rounds, six failure stages each); shared source failure rollback (32 rounds)");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=c17 -Wall -Wextra -Werror -Wno-unused-parameter -O2 $flags "$work/test.c" -o "$work/test"
    "$work/test"
done

# Exercise the real client encoder and all three public block operations.
# The production declaration is used for the wire fields, with a stub
# transport solely to observe whether a request would have been sent.
cat > "$work/wire.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
typedef uint32_t u32_t;
typedef uint8_t u8_t;
#define PAGE_SIZE 4096
#define VM_PROC_NR 8
#define VM_MAPCACHEPAGE 1
#define VM_SETCACHEPAGE 2
#define VM_FORGETCACHEPAGE 3
#define VM_CLEARCACHE 4
#define VMC_NO_INODE 0
#define NO_DEV 0
#define OK 0
#define MAP_FAILED ((void *)-1)
#define panic(...) abort()
#define _ASSERT_MSG_SIZE(x)
C
awk '/^typedef struct \{/{hold=$0 ORS;active=1;next} active{hold=hold $0 ORS} /^} mess_vmmcp;/{printf "%s",hold;found=1;exit} /^} /{active=0} END{if(!found)exit 1}' "$root/minix/include/minix/ipc.h" >> "$work/wire.c"
cat >> "$work/wire.c" <<'C'
typedef struct {mess_vmmcp m_vmmcp;struct {void *addr;} m_vmmcp_reply;} message;
static unsigned calls,expected_pages;
static int expected_call;
static int _taskcall(int dst,int call,message *m)
{
    assert(dst==VM_PROC_NR && call==expected_call);
    assert(m->m_vmmcp.pages==expected_pages);
    assert(m->m_vmmcp.dev==2 && m->m_vmmcp.dev_offset==PAGE_SIZE);
    if(call!=VM_FORGETCACHEPAGE) {
        assert(m->m_vmmcp.ino==3 && m->m_vmmcp.ino_offset==2*PAGE_SIZE);
        assert(m->m_vmmcp.flags_ptr!=NULL);
    }
    ++calls;
    m->m_vmmcp_reply.addr=(void *)(uintptr_t)0x40000000;
    return OK;
}
C
awk '/^static int vm_cachecall\(/{p=1;n++} /^int$/{p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/lib/libsys/vm_cache.c" >> "$work/wire.c"
cat >> "$work/wire.c" <<'C'
int main(void)
{
    u32_t flags=0;
    int bad[]={INT_MIN,-PAGE_SIZE,0,1,PAGE_SIZE-1,PAGE_SIZE+1,
        256*PAGE_SIZE,257*PAGE_SIZE,1024*PAGE_SIZE,INT_MAX};
    for(unsigned i=0;i<sizeof(bad)/sizeof(*bad);i++) {
        assert(vm_map_cacheblock(2,PAGE_SIZE,3,2*PAGE_SIZE,&flags,bad[i])==MAP_FAILED);
        assert(vm_set_cacheblock((void *)1,2,PAGE_SIZE,3,2*PAGE_SIZE,&flags,bad[i],0)==EINVAL);
        assert(vm_forget_cacheblock(2,PAGE_SIZE,bad[i])==EINVAL);
        assert(calls==0);
    }
    for(unsigned pages=1;pages<=255;pages++) {
        expected_pages=pages;
        int bytes=pages*PAGE_SIZE;
        expected_call=VM_MAPCACHEPAGE;
        assert(vm_map_cacheblock(2,PAGE_SIZE,3,2*PAGE_SIZE,&flags,bytes)==(void *)(uintptr_t)0x40000000);
        expected_call=VM_SETCACHEPAGE;
        assert(vm_set_cacheblock((void *)1,2,PAGE_SIZE,3,2*PAGE_SIZE,&flags,bytes,0)==OK);
        expected_call=VM_FORGETCACHEPAGE;
        assert(vm_forget_cacheblock(2,PAGE_SIZE,bytes)==OK);
    }
    assert(calls==3*255);
    puts("PASS: actual cache IPC encoder preserves all 255 valid page counts and rejects 30 invalid requests without IPC");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=c17 -Wall -Wextra -Werror -O2 $flags "$work/wire.c" -o "$work/wire"
    "$work/wire"
done
