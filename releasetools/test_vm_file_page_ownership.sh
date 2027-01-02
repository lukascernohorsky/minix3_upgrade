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
#include "minix/hash.h"
#define ex64lo(x) ((uint32_t)(x))
#define ex64hi(x) ((uint32_t)((x)>>32))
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
    int (*ev_copy)(struct vir_region *,struct vir_region *);
    int (*ev_reference)(struct phys_region *,struct phys_region *);
} mem_type_t;
struct phys_region {
    struct phys_block *ph;
    struct vir_region *parent;
    vir_bytes offset;
    mem_type_t *memtype;
    struct phys_region *next_ph_list;
    int written;
};
struct vmproc { struct {int state;} vm_pt; int vm_slot,vm_flags; void *vm_boot; };
#define NR_BOOT_MODULES 1
#define NR_PROCS 2
#define VMF_INUSE 1
#define VMF_EXITING 2
static struct vmproc vmproc[NR_PROCS];
#define process vmproc[0]
struct fdref { int refs; ino_t ino; dev_t dev; int fd; };
struct vir_region {
    unsigned flags; struct phys_region *page; struct vmproc *parent;
    phys_bytes leaf; vir_bytes vaddr,length; mem_type_t *def_memtype;
    union { struct phys_block *pb_cache;
        struct {struct fdref *fdref; u64_t offset; unsigned clearend; int inited; unsigned shared;} file; } param;
};
C
awk '/^struct phys_block \{/ {p=1;n++} p{print} p&&/^};/{p=0} END{if(n!=1)exit 1}' "$root/minix/servers/vm/region.h" >> "$work/test.c"
awk '/^#define PBF_INCACHE/ {p=1;n++} /^typedef struct vir_region/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/region.h" >> "$work/test.c"
cat "$root/minix/servers/vm/cache.h" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static unsigned slabs, released[3], publishes;
#if MINIX_IPC_CONFIG_NATIVE_AMD64
static unsigned unpins;
#endif
static int evict_on_slab;
static unsigned evict_delay;
void rmcache(struct cached_page *);
int cache_freepages(int);
static int fail_alloc,fail_slab,fail_stage,fail_copy,fail_clear,fail_publish;
static unsigned slab_calls;
static unsigned char frames[3][VM_PAGE_SIZE];
static int taken[3];
static void *slab_alloc(size_t n) {
    if(fail_slab || (fail_stage && ++slab_calls==2))return NULL;
    if(evict_on_slab && (!evict_delay || !--evict_delay)) {evict_on_slab=0;assert(cache_freepages(1)==1);}
    void *p=calloc(1,n); if(p) ++slabs; return p;
}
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
    assert(p==&process);
    if(r->page==candidate) {
        assert(!r->leaf && candidate->ph->phys!=MAP_NONE);
        if(fail_publish)return ENOMEM;
        r->leaf=candidate->ph->phys;candidate->written=1;++publishes;return OK;
    }
    assert(r->page->ph!=candidate->ph);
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
    return active_region->leaf && (!wr || active_region->page->memtype!=active_region->def_memtype || active_region->flags==(VR_ANON|VR_WRITABLE)) ? OK : EFAULT;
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
int mappedfile_copy(struct vir_region *,struct vir_region *);
static mem_type_t mem_type_anon={release_mapping,anon_writable,fail_source_fault,NULL,NULL},
    mem_type_mappedfile={release_mapping,mapped_writable,mapped_fault,mappedfile_copy,NULL},
    mem_type_shared={release_mapping,mapped_writable,shared_pagefault,NULL,NULL};
void pb_unreferenced(struct vir_region *,struct phys_region *,int);
#define roundup(x,y) ((((x)+(y)-1)/(y))*(y))
typedef uint16_t u16_t;
static struct fdref file_ref;
static struct fdref *fdref_dedup_or_new(ino_t ino,dev_t dev,int fd,int close,int *adopted)
{assert(fd==7 && close); if(!file_ref.refs) file_ref=(struct fdref){0,ino,dev,fd};
    else assert(file_ref.ino==ino && file_ref.dev==dev && file_ref.fd==fd);
    *adopted=1;return &file_ref;}
static void fdref_ref(struct fdref *fd,struct vir_region *r)
{assert(fd==&file_ref && (!r->param.file.fdref || r->param.file.fdref==fd));++fd->refs;r->param.file.fdref=fd;}
static void fdref_deref(struct vir_region *r)
{assert(r->param.file.fdref==&file_ref && file_ref.refs>0);--file_ref.refs;r->param.file.fdref=NULL;}
static int cache_writable(struct phys_region *pr){return pr->ph->phys!=MAP_NONE;}
static int cache_pagefault(struct vmproc *,struct vir_region *,struct phys_region *,int,vfs_callback_t,void *,int,int *);
static mem_type_t mem_type_cache={release_mapping,cache_writable,cache_pagefault,NULL,NULL};
#define PAGE_SIZE VM_PAGE_SIZE
#define MINIX_AMD64_BOOT_ANON_BASE UINT64_C(0x50000000)
#define MINIX_AMD64_BOOT_ANON_END UINT64_C(0x51000000)
#define VM_MMAPBASE MINIX_AMD64_BOOT_ANON_BASE
#define VM_MMAPTOP MINIX_AMD64_BOOT_ANON_END
#define MFS_PROC_NR 0
typedef struct {int m_source; struct {dev_t dev; u64_t dev_offset; off_t ino_offset; ino_t ino; unsigned pages;} m_vmmcp; struct {void *addr;} m_vmmcp_reply;} message;
static struct vir_region remap;
static int vm_isokendpt(int ep,int *n){assert(ep==0);*n=0;return OK;}
static struct vir_region *map_page_region(struct vmproc *p,vir_bytes min,vir_bytes max,vir_bytes n,unsigned flags,int mf,mem_type_t *mt)
{assert(p==&process && min==VM_MMAPBASE && max==VM_MMAPTOP && n==VM_PAGE_SIZE && !mf && !remap.length);remap=(struct vir_region){.parent=p,.vaddr=min,.length=n,.flags=flags,.def_memtype=mt};active_region=&remap;return &remap;}
static int map_unmap_region(struct vmproc *p,struct vir_region *r,vir_bytes off,vir_bytes len)
{assert(p==&process && r==&remap && !off && len==r->length);r->leaf=0;
    if(r->page){struct phys_region *pr=r->page;pb_unreferenced(r,pr,1);SLABFREE(pr);}r->length=0;return OK;}
#if MINIX_IPC_CONFIG_NATIVE_AMD64
static void vm_native_mfs_cache_unpin(struct phys_block *pb)
{assert(pb->flags&PBF_NATIVE_CACHE);pb->flags&=~PBF_NATIVE_CACHE;++unpins;}
#endif

C
awk '/^struct[[:space:]]+phys_block \*pb_new\(/ {p=1;n++} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pb.c" >> "$work/test.c"
awk '/^int map_pf\(struct vmproc/{p=1} p{print} p&&/^}/{exit}' "$root/minix/servers/vm/region.c" >> "$work/test.c"
awk '/^void map_discard_file_placeholder\(/{p=1;n++} p{print} p&&/^}/{p=0} END{if(n!=1)exit 1}' "$root/minix/servers/vm/region.c" >> "$work/test.c"
awk '/^static int shared_pagefault\(struct vmproc/{n++;if(n==2)p=1} p{print} p&&/^}/{exit} END{if(n!=2)exit 1}' "$root/minix/servers/vm/mem_shared.c" >> "$work/test.c"
awk '/^#define HASHSIZE/ {p=1;n++} /^int cache_freepages\(/ {end=1} p{print} end&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/vm/cache.c" >> "$work/test.c"
# Common fork metadata clone: use real page and file-reference copy
# functions, with a one-slot region allocator and destructor boundary.
cat >> "$work/test.c" <<'C'
static unsigned phys_slot(vir_bytes n){assert(n==VM_PAGE_SIZE);return 1;}
static unsigned physregions(struct vir_region *r){return r->page!=NULL;}
static struct vir_region *region_new(struct vmproc *p,vir_bytes va,vir_bytes len,int flags,mem_type_t *mt)
{
    struct vir_region *r;
    if(!SLABALLOC(r))return NULL;
    *r=(struct vir_region){.parent=p,.vaddr=va,.length=len,.flags=(unsigned)flags,.def_memtype=mt};
    return r;
}
static int map_free(struct vir_region *r)
{
    if(r->page){struct phys_region *pr=r->page;pb_unreferenced(r,pr,1);SLABFREE(pr);}
    if(r->param.file.inited){assert(r->param.file.fdref==&file_ref && file_ref.refs>0);--file_ref.refs;}
    SLABFREE(r);return OK;
}
C
awk '/^int mappedfile_copy\(/ {p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/vm/mem_file.c" >> "$work/test.c"
awk '/^struct vir_region \*map_copy_region\(struct vmproc \*vmp, struct vir_region \*vr\)/ {p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/vm/region.c" >> "$work/test.c"
awk '/^int mappedfile_setfile\(/ {p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/vm/mem_file.c" >> "$work/test.c"
awk '/^static int native_mfs_cache_reusable\(/ {p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/vm/mem_cache.c" >> "$work/test.c"
awk '/^static int native_mfs_cache_reattachable\(/ {p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/vm/mem_cache.c" >> "$work/test.c"
awk '/^int$/ {last=$0;next} /^do_mapcache\(/ {p=1;n++;print "int"} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/vm/mem_cache.c" >> "$work/test.c"
awk '/^static int cache_pagefault\(/ {n++;if(n==2)p=1} p{print} p&&/^}/{exit} END{if(n!=2)exit 1}' "$root/minix/servers/vm/mem_cache.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static int mapped_fault(struct vmproc *vmp,struct vir_region *r,
    struct phys_region *pr,int write,vfs_callback_t cb,void *state,int len,int *io)
{
    (void)vmp;(void)cb;(void)state;(void)len;(void)io;
    assert(write);
    return mem_cow(r,pr,MAP_NONE,MAP_NONE,17);
}
#define VMVFSREQ_FDIO 103
static int vfs_request(int req,int fd,struct vmproc *p,u64_t off,unsigned size,
    vfs_callback_t cb,void *arg,void *state,int n)
{(void)req;(void)fd;(void)p;(void)off;(void)size;(void)cb;(void)arg;(void)state;(void)n;
    assert(!"ordinary resident-file fixture unexpectedly requested I/O");return EIO;}
C
awk '/^static int cow_block\(/ {p=1;n++} /^static int mappedfile_sanitycheck\(/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/mem_file.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
C
awk '/^static void mappedfile_split\(struct vmproc/{n++;if(n==2)p=1} p{print} END{if(n!=2)exit 1}' "$root/minix/servers/vm/mem_file.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void unmap(struct vir_region *r)
{
    struct phys_region *pr=r->page;
    r->leaf=0;
    pb_unreferenced(r,pr,1);
    SLABFREE(pr);
}
int main(void)
{
    for (unsigned round=0;round<32;round++) {
        struct vir_region r={.parent=&process,.vaddr=0x50000000,
            .length=VM_PAGE_SIZE,.def_memtype=&mem_type_mappedfile};
        struct phys_block *placeholder=pb_new(MAP_NONE);
        assert(placeholder && pb_reference(placeholder,0,&r,&mem_type_mappedfile));
        map_discard_file_placeholder(&r,17);
        assert(!r.page && !r.leaf && !slabs);
        map_discard_file_placeholder(&r,17);
        assert(!r.page && !slabs);
        struct phys_block *resident=pb_new(CLICK2ABS(alloc_mem(1,0)));
        assert(resident && pb_reference(resident,0,&r,&mem_type_mappedfile));
        map_discard_file_placeholder(&r,17);
        assert(r.page && r.page->ph==resident && resident->refcount==1);
        unmap(&r);
        assert(!r.page && !slabs && !taken[1]);
    }
    assert(released[1]==32);
    memset(released,0,sizeof(released));
    puts("PASS: failed file read drops only its empty slot; resident backing survives (32 cycles)");

    for(unsigned round=0;round<32;round++) {
        struct vir_region original={.parent=&process,.vaddr=0x50000000,.length=2*VM_PAGE_SIZE,
            .def_memtype=&mem_type_mappedfile}, left={.parent=&process,.vaddr=0x50000000,
            .length=VM_PAGE_SIZE,.def_memtype=&mem_type_mappedfile}, right={.parent=&process,
            .vaddr=0x50001000,.length=VM_PAGE_SIZE,.def_memtype=&mem_type_mappedfile};
        int shared=round%2, adopted=0; unsigned tail=shared ? 0 : 17;
        assert(mappedfile_setfile(&original,7,3*VM_PAGE_SIZE,1,9,tail,shared,0,1,&adopted)==OK);
        assert(adopted && file_ref.refs==1);
        mappedfile_split(&process,&original,&left,&right);
        assert(file_ref.refs==3 && left.param.file.shared==(unsigned)shared && right.param.file.shared==(unsigned)shared);
        assert(left.param.file.offset==3*VM_PAGE_SIZE && right.param.file.offset==4*VM_PAGE_SIZE);
        assert(!left.param.file.clearend && right.param.file.clearend==tail);
        mappedfile_delete(&original);
        assert(file_ref.refs==2 && !original.param.file.inited);
        mappedfile_lowshrink(&right,0);
        assert(right.param.file.offset==4*VM_PAGE_SIZE);
        mappedfile_delete(&left);
        assert(file_ref.refs==1 && right.param.file.inited && right.param.file.fdref==&file_ref);
        mappedfile_delete(&right);
        assert(!file_ref.refs && !right.param.file.inited && !slabs);
        /* This two-page region now has only its first page; the old
         * private tail was on the removed final page, not the first. */
        assert(mappedfile_setfile(&original,7,3*VM_PAGE_SIZE,1,9,tail,shared,0,1,&adopted)==OK);
        mappedfile_highshrink(&original,VM_PAGE_SIZE);
        assert(!original.param.file.clearend && original.param.file.offset==3*VM_PAGE_SIZE);
        mappedfile_delete(&original);
        assert(!file_ref.refs && !slabs);
    }
    puts("PASS: actual mapped-file split, shrink and final descriptor reference retirement (32 ordinary cycles)");

    /* The actual mapped-file fault routine services two ordinary mappings
     * of a single cached file page. A private write must not modify the
     * read-only shared view or cache. No live target page table is used. */
    for (unsigned round=0;round<32;round++) {
        struct vir_region a={.parent=&process,.vaddr=0x50000000,.length=VM_PAGE_SIZE,
            .def_memtype=&mem_type_mappedfile}, b={.parent=&process,.vaddr=0x60000000,
            .length=VM_PAGE_SIZE,.def_memtype=&mem_type_mappedfile,.flags=VR_WRITABLE};
        int adopted=0, io=0;
        struct phys_block *cached=pb_new(CLICK2ABS(alloc_mem(1,0)));
        assert(cached && addcache(1,0,9,0,0,cached)==OK);
        memset(frames[1],0x41,VM_PAGE_SIZE);
        assert(mappedfile_setfile(&a,7,0,1,9,0,1,0,1,&adopted)==OK && adopted);
        assert(mappedfile_setfile(&b,7,0,1,9,0,0,0,1,&adopted)==OK && adopted);
        assert(a.param.file.shared && !b.param.file.shared && file_ref.refs==2);
        mem_type_mappedfile.ev_pagefault=mappedfile_pagefault;
        active_region=&a;
        assert(map_pf(&process,&a,0,0,NULL,NULL,0,&io)==OK);
        active_region=&b;
        assert(map_pf(&process,&b,0,0,NULL,NULL,0,&io)==OK);
        assert(a.page->ph==cached && b.page->ph==cached && cached->refcount==3);
        assert(map_pf(&process,&b,0,1,NULL,NULL,0,&io)==OK);
        assert(b.page->ph!=cached && b.page->memtype==&mem_type_anon);
        assert(a.page->ph==cached && cached->refcount==2 && frames[1][17]==0x41);
        frames[ABS2CLICK(b.page->ph->phys)][17]=0x42;
        assert(frames[1][17]==0x41);
        struct vir_region *copy=map_copy_region(&vmproc[1],&a);
        assert(copy && copy->param.file.shared && copy->page->ph==cached && file_ref.refs==3);
        assert(map_free(copy)==OK && cached->refcount==2 && file_ref.refs==2);
        unmap(&b);unmap(&a);file_ref.refs=0;
        rmcache(find_cached_page_byino(1,9,0,0));
        assert(!slabs && !cached_pages && !taken[1] && !taken[2]);
        mem_type_mappedfile.ev_pagefault=mapped_fault;
    }
    memset(released,0,sizeof(released));
    puts("PASS: ordinary shared file read and private COW retain distinct file contents (32 cycles)");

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
        struct cached_page *cp=find_cached_page_bydev(1,0,VMC_NO_INODE,0,0);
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
        assert(!taken[2] && slabs==0 && !cached_pages && !lru_oldest && !lru_newest);
        assert(released[1]==round+1 && released[2]==6*(round+1));
    }
    for(unsigned round=0;round<32;round++) {
        struct vir_region src={.parent=&process,.flags=VR_WRITABLE,
            .vaddr=0x50000000,.length=VM_PAGE_SIZE,.def_memtype=&mem_type_mappedfile};
        int adopted=0,io=0;
        struct phys_block *original=pb_new(CLICK2ABS(alloc_mem(1,0)));
        assert(addcache(1,0,9,0,0,original)==OK);
        assert(mappedfile_setfile(&src,7,0,1,9,0,0,1,1,&adopted)==OK && adopted);
        assert(src.page && src.page->ph==original && src.page->memtype==&mem_type_mappedfile);
        active_region=&src;
        assert(map_pf(&process,&src,0,1,NULL,NULL,0,&io)==OK);
        struct phys_block *private=src.page->ph;
        assert(private!=original && pb_exclusive_mapping(src.page) && src.page->memtype==&mem_type_anon);
        unsigned baseline=slabs;
        fail_slab=1;
        assert(!map_copy_region(&vmproc[1],&src));fail_slab=0;
        assert(slabs==baseline && file_ref.refs==1 && private->refcount==1);
        fail_stage=1;slab_calls=0;
        assert(!map_copy_region(&vmproc[1],&src));fail_stage=0;
        assert(slabs==baseline && file_ref.refs==1 && private->refcount==1);
        struct vir_region *dst=map_copy_region(&vmproc[1],&src);
        assert(dst && dst->parent==&vmproc[1] && dst->def_memtype==&mem_type_mappedfile);
        assert(dst->page && dst->page->ph==private && dst->page->memtype==&mem_type_anon);
        assert(private->refcount==2 && file_ref.refs==2 && pb_cache_only(original));
        assert(!anon_writable(src.page) && !anon_writable(dst->page));
        assert(map_free(dst)==OK && private->refcount==1 && file_ref.refs==1 && anon_writable(src.page));
        unmap(&src);--file_ref.refs;rmcache(find_cached_page_bydev(1,0,VMC_NO_INODE,0,0));
        assert(!slabs && !cached_pages && !file_ref.refs && !taken[1] && !taken[2]);
    }
    puts("PASS: common fork preserves private file COW page type and file reference (32 lifecycles)");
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
    for(unsigned round=0;round<32;round++) {
        struct vir_region r={.parent=&process,.vaddr=0x50000000,
            .length=VM_PAGE_SIZE,.def_memtype=&mem_type_mappedfile};
        struct phys_block *pb=pb_new(CLICK2ABS(alloc_mem(1,0)));
        assert(addcache(1,0,9,0,0,pb)==OK);
        struct cached_page *cp=find_cached_page_bydev(1,0,VMC_NO_INODE,0,0);
        /* The first lookup is a hint. Either slab allocation may evict
         * a cache-only file page before any mapping owns it. */
        if(round%8<2){evict_on_slab=1;evict_delay=1+round%2;}
        else if(round%8==2)fail_publish=1;
        else if(round%8==3)fail_slab=1;
        else if(round%8==4){fail_stage=1;slab_calls=0;}
        int adopted=0;
        /* Alternate inode/offset and device/offset lookup paths. */
        ino_t file_ino=round<16 ? 9 : VMC_NO_INODE;
        assert(mappedfile_setfile(&r,7,0,1,file_ino,0,0,1,1,&adopted)==OK && adopted);
        if(round%8<2)assert(!r.page && !r.leaf && !cached_pages && !taken[1]);
        else if(round%8>=2 && round%8<=4){assert(!r.page && !r.leaf && pb_cache_only(pb));rmcache(cp);}
        else {assert(r.page && r.leaf==pb->phys && pb->refcount==2);rmcache(cp);unmap(&r);}
        fail_publish=fail_slab=fail_stage=0;
        assert(file_ref.refs==1);file_ref.refs=0;
        assert(!evict_on_slab && !slabs && !cached_pages && !taken[1]);

        /* A one-shot cache entry is not attachable during prefill. */
        pb=pb_new(CLICK2ABS(alloc_mem(1,0)));
        assert(addcache(1,0,9,0,VMSF_ONCE,pb)==OK);
        r=(struct vir_region){.parent=&process,.vaddr=0x50000000,
            .length=VM_PAGE_SIZE,.def_memtype=&mem_type_mappedfile};
        fail_slab=1;
        assert(mappedfile_setfile(&r,7,0,1,9,0,0,1,1,&adopted)==OK && !r.page);
        fail_slab=0;
        assert(file_ref.refs==1);file_ref.refs=0;
        rmcache(find_cached_page_bydev(1,0,VMC_NO_INODE,0,0));
        assert(!slabs && !cached_pages && !taken[1]);

        /* Exercise actual do_mapcache and cache_pagefault, including
         * metadata pressure before lookup and a failed leaf publication. */
        pb=pb_new(CLICK2ABS(alloc_mem(1,0)));
#if MINIX_IPC_CONFIG_NATIVE_AMD64
        pb->flags|=PBF_NATIVE_CACHE;
#endif
        assert(addcache(1,0,9,0,0,pb)==OK);
        cp=find_cached_page_bydev(1,0,VMC_NO_INODE,0,0);
        process.vm_pt.state=MINIX_IPC_CONFIG_NATIVE_AMD64 ? PT64_VM_SEALED : 0;
        message m={.m_vmmcp={.dev=1,.ino=9,.pages=1}};
        if(round%8<2){evict_on_slab=1;evict_delay=1+round%2;}
        else if(round%8==2)fail_publish=1;
        else if(round%8==3)fail_slab=1;
        else if(round%8==4){fail_stage=1;slab_calls=0;}
        int status=do_mapcache(&m);
        if(round%8<2){assert(status==ENOENT && !taken[1] && !cached_pages);}
        else if(round%8>=2 && round%8<=4){assert(status==ENOMEM && pb_cache_only(pb));rmcache(cp);}
        else {assert(status==OK && remap.page->ph==pb && remap.leaf==pb->phys);
            assert(map_unmap_region(&process,&remap,0,VM_PAGE_SIZE)==OK);
            assert(pb_cache_only(pb));rmcache(cp);}
        fail_publish=fail_slab=fail_stage=0;
        process.vm_pt.state=0;
        assert(!remap.length && !remap.page && !evict_on_slab && !slabs && !cached_pages && !taken[1]);
    }
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    for(unsigned round=0;round<32;round++) {
        struct vir_region live={.parent=&process};
        struct phys_block *pb=pb_new(CLICK2ABS(alloc_mem(1,0)));
        pb->flags|=PBF_NATIVE_CACHE;
        assert(pb_reference(pb,0,&live,&mem_type_mappedfile));
        assert(addcache(1,0,9,0,0,pb)==OK);
        struct cached_page *cp=find_cached_page_bydev(1,0,VMC_NO_INODE,0,0);
        process.vm_pt.state=PT64_VM_SEALED;
        message m={.m_vmmcp={.dev=1,.ino=9,.pages=1}};
        assert(do_mapcache(&m)==EBUSY && pb->refcount==2 && !remap.length &&
            find_cached_page_bydev(1,0,VMC_NO_INODE,0,0)==cp);
        rmcache(cp);unmap(&live);process.vm_pt.state=0;
        assert(!slabs && !cached_pages && !taken[1]);
    }
    puts("PASS: native busy cache attachment is not a cache miss (32 lifecycles)");
#endif
    puts("PASS: actual file prefill and filesystem cache attachment under metadata pressure and failed publication (32 lifecycles each)");
    puts("PASS: ordinary file cache mapping/transactional COW/reference retirement (32 rounds, six failure stages each); shared source failure rollback (32 rounds)");
    return 0;
}
C
for native in 0 1; do
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -DMINIX_IPC_CONFIG_NATIVE_AMD64="$native" -I"$root/minix/include" -std=c17 -Wall -Wextra -Werror -Wno-unused-parameter -O2 $flags "$work/test.c" -o "$work/test"
    "$work/test"
done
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
