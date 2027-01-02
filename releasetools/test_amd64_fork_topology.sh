#!/bin/sh
# Actual native fork region metadata preparation on inert owned frames.
# A local bounded fixture replaces the slab, AVL and page-table machinery.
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
#define NONE (-1)
#define NR_PROCS 8
#define NR_BOOT_MODULES 2
#define INIT_PROC_NR 0
#define RS_PROC_NR 1
#define PT64_BOOT_BIND_PAGES 16
#define PT64_VM_INACTIVE 1
#define PT64_VM_SEALED 2
#define VMF_INUSE 1
#define VMF_EXITING 2
#define VM_PT64_USER 1u
#define VM_PT64_WRITE 2u
#define VM_PT64_EXEC 4u
#define VM_PAGE_SIZE UINT64_C(4096)
#define MINIX_AMD64_USER_ANON_BASE UINT64_C(0x52000000)
#define MINIX_AMD64_USER_ANON_END UINT64_C(0x53000000)
#define MINIX_AMD64_BOOT_ANON_BASE UINT64_C(0x50000000)
#define MINIX_AMD64_BOOT_ANON_END UINT64_C(0x51000000)
#define MINIX_AMD64_BOOT_ALLOC_LIMIT UINT64_C(0x80000000)
#define MAP_NONE UINT64_MAX
#define NO_DEV 0
#define VMC_NO_INODE 0
#define VM_PT64_OK 0
#define VM_PT64_MISSING 1
#define WMF_OVERWRITE 1
#define VR_ANON 0x100
#define VR_WRITABLE 0x001
#define VR_BOOT_PINNED 0x1000
#define VR_BOOT_EXEC 0x2000
#define VR_BOOT_FORK_ANON 0x4000
#define USE(x,code) do { (void)(x); code } while(0)
#define panic(...) abort()
#define __arraycount(a) (sizeof(a)/sizeof((a)[0]))
#define VMCTL_AMD64_VERIFY_USER_CACHE 99
#define VMCTL_AMD64_EXEC_RECEIPT 54
#define SYS_VMCTL 1
typedef uint64_t phys_bytes,vir_bytes,u64_t,vmctl_pdbr_t;
typedef int endpoint_t;
typedef struct {int SVMCTL_WHO,SVMCTL_PARAM,SVMCTL_VALUE;void *SVMCTL_PTROOT_V;phys_bytes SVMCTL_PTROOT;} message;
typedef uint32_t u32_t;
struct vm_pt64_user_page {uint64_t va,phys;unsigned prot;};
struct pt64_vm_boot_page {uint64_t va,phys;unsigned prot;};
struct vm_pt64_mapping {uint64_t phys;unsigned prot;};
struct vm_pt64 {struct pt64_vm_boot_page pages[5];int present[5];};
typedef struct {int state;struct vm_pt64 pt_tree;} pt_t;
struct vir_region;
typedef struct mem_type {int (*ev_copy)(struct vir_region *,struct vir_region *);} mem_type_t;
static int fixture_file_copy(struct vir_region *,struct vir_region *);
static mem_type_t boot_pinned_type,mem_type_anon,mem_type_mappedfile={fixture_file_copy};
struct fdref {int fd,refcount;unsigned dev,ino;void *close_request;};
struct phys_block;
struct phys_region {
    struct phys_block *ph;
    struct vir_region *parent;
    vir_bytes offset;
    mem_type_t *memtype;
    struct phys_region *next_ph_list;
};
struct phys_block {struct phys_region *firstregion;phys_bytes phys;u32_t refcount;unsigned flags;};
struct vir_region {
    struct vmproc *parent;
    vir_bytes vaddr,length;
    unsigned flags;
    mem_type_t *def_memtype;
    struct phys_region **physblocks;
    struct {struct {int inited;struct fdref *fdref;u64_t offset;unsigned clearend,shared;} file;} param;
};
typedef struct {struct vir_region *r[8];size_t n;} avl_t;
typedef avl_t region_avl;
typedef struct {avl_t *a;size_t i;} region_iter;
struct vmproc {
    int vm_slot,vm_endpoint,vm_flags;
    void *vm_boot;
    pt_t vm_pt;
    vir_bytes vm_total,vm_total_max;
    avl_t vm_regions_avl;
};
static int fixture_file_copy(struct vir_region *old,struct vir_region *copy)
{assert(old->param.file.inited && old->param.file.fdref);copy->param.file=old->param.file;++copy->param.file.fdref->refcount;return OK;}
static struct vmproc vmproc[NR_PROCS];
static struct retired_exec_slot {struct vmproc image;int valid;size_t journal_count;endpoint_t journal_endpoint;phys_bytes journal_root,journal_new_root;uint64_t journal_transaction;} retired_execs[NR_PROCS];
static struct {uint64_t user_end;} kernel_boot_info={UINT64_C(1)<<47};
static unsigned allocs,live,fail_at;
static unsigned transfers,fail_transfer,track_owners,released_frames[5];
static struct vm_pt64 *tracking_tree;
static int vm_pt64_lookup(struct vm_pt64 *pt,vir_bytes va,struct vm_pt64_mapping *out)
{
    for(size_t i=0;i<5;i++) if(pt->present[i]&&pt->pages[i].va==va) {
        *out=(struct vm_pt64_mapping){pt->pages[i].phys,pt->pages[i].prot};
        return VM_PT64_OK;
    }
    return VM_PT64_MISSING;
}
static int pt_writemap(struct vmproc *p,pt_t *pt,vir_bytes va,phys_bytes pa,
    size_t bytes,unsigned flags,unsigned wmf)
{
    assert(!p&&pt->state==PT64_VM_INACTIVE&&pa==MAP_NONE&&bytes==VM_PAGE_SIZE&&
        !flags&&wmf==WMF_OVERWRITE);
    for(size_t i=0;i<5;i++) if(pt->pt_tree.present[i]&&pt->pt_tree.pages[i].va==va) {
        if(++transfers==fail_transfer)return ENOMEM;
        pt->pt_tree.present[i]=0;return OK;
    }
    assert(0);return EFAULT;
}
static void *allocate(size_t size)
{
    if (++allocs==fail_at) return NULL;
    void *p=calloc(1,size);
    assert(p);++live;return p;
}
static void release(void *p){assert(p&&live);--live;free(p);}
static struct vir_region *region_search_root(avl_t *a){return a->n ? a->r[0] : NULL;}
static void region_start_iter_least(avl_t *a,region_iter *it){*it=(region_iter){a,0};}
static struct vir_region *region_get_iter(region_iter *it)
{return it->i<it->a->n?it->a->r[it->i]:NULL;}
static void region_incr_iter(region_iter *it){++it->i;}
static void region_insert(avl_t *a,struct vir_region *r)
{
    assert(a->n<8 && (!a->n||a->r[a->n-1]->vaddr+a->r[a->n-1]->length<=r->vaddr));
    a->r[a->n++]=r;
}
static void region_remove(avl_t *a,vir_bytes va)
{
    assert(a->n && a->r[0]->vaddr==va);
    memmove(a->r,a->r+1,(--a->n)*sizeof(*a->r));
    a->r[a->n]=NULL;
}
static struct vir_region *region_new(struct vmproc *p,vir_bytes va,vir_bytes len,
    unsigned flags,mem_type_t *mt)
{
    struct vir_region *r=allocate(sizeof(*r));
    if(!r)return NULL;
    r->physblocks=allocate(len/VM_PAGE_SIZE*sizeof(*r->physblocks));
    if(!r->physblocks){release(r);return NULL;}
    r->parent=p;r->vaddr=va;r->length=len;r->flags=flags;r->def_memtype=mt;
    return r;
}
static struct phys_region *physblock_get(struct vir_region *r,vir_bytes off)
{assert(off<r->length && !(off%VM_PAGE_SIZE));return r->physblocks[off/VM_PAGE_SIZE];}
static struct vir_region *map_lookup(struct vmproc *p,vir_bytes va,struct phys_region **pr)
{
    for(size_t i=0;i<p->vm_regions_avl.n;i++) {
        struct vir_region *r=p->vm_regions_avl.r[i];
        if(va>=r->vaddr&&va-r->vaddr<r->length) {
            *pr=physblock_get(r,va-r->vaddr);return r;
        }
    }
    *pr=NULL;return NULL;
}
static struct phys_block *pb_new(phys_bytes pa)
{struct phys_block *pb=allocate(sizeof(*pb)); if(pb)pb->phys=pa;return pb;}
static void pb_free(struct phys_block *pb)
{assert(!pb->refcount&&pb->phys==MAP_NONE);release(pb);}
static struct phys_region *pb_reference(struct phys_block *pb,vir_bytes off,
    struct vir_region *r,mem_type_t *mt)
{
    struct phys_region *pr=allocate(sizeof(*pr));if(!pr)return NULL;
    assert(!pb->refcount&&!r->physblocks[off/VM_PAGE_SIZE]);
    pr->parent=r;pr->ph=pb;pr->offset=off;pr->memtype=mt;
    pb->firstregion=pr;pb->refcount=1;r->physblocks[off/VM_PAGE_SIZE]=pr;
    r->parent->vm_total+=VM_PAGE_SIZE;
    if(r->parent->vm_total>r->parent->vm_total_max)
        r->parent->vm_total_max=r->parent->vm_total;
    return pr;
}
static int map_free(struct vir_region *r)
{
    /* The host fixture counts release claims for every detached frame
     * independently of metadata. A pinned reference never claims it. */
    for(vir_bytes off=0;off<r->length;off+=VM_PAGE_SIZE) {
        struct phys_region *pr=physblock_get(r,off);
        if(!pr)continue;
        assert(pr->ph->refcount==1&&pr->ph->firstregion==pr);
        if(track_owners&&pr->memtype==&mem_type_anon) {
            for(size_t i=0;i<5;i++) if(tracking_tree->pages[i].phys==pr->ph->phys) {
                assert(!tracking_tree->present[i]&&!released_frames[i]);
                ++released_frames[i];
            }
        }
        r->parent->vm_total-=VM_PAGE_SIZE;
        release(pr->ph);release(pr);
    }
    if (r->def_memtype==&mem_type_mappedfile && r->param.file.inited) {
        assert(r->param.file.fdref && r->param.file.fdref->refcount>0);--r->param.file.fdref->refcount;
    }
    release(r->physblocks);release(r);return OK;
}
static int vm_native_rs_image(struct vmproc *p){(void)p;return 0;}
static int vm_native_user_anon_owner(struct vmproc *p){return p==&vmproc[p->vm_slot] && p->vm_pt.state==PT64_VM_SEALED;}
static unsigned borrowed_verifications,typed_fixture;
static int native_pt_target(pt_t *pt,endpoint_t *ep,phys_bytes *root){
    assert(pt==&vmproc[5].vm_pt);*ep=vmproc[5].vm_endpoint;*root=0x9000;return OK;
}
static int sys_vmctl_get_pdbr(endpoint_t ep,vmctl_pdbr_t *root){assert(ep==vmproc[5].vm_endpoint);*root=0x9000;return OK;}
static int fixture_exec_receipt(message *m);
static int _kernel_call(int call,message *m){
    if(m->SVMCTL_PARAM==VMCTL_AMD64_EXEC_RECEIPT){assert(call==SYS_VMCTL);return fixture_exec_receipt(m);}
    const vir_bytes base=MINIX_AMD64_USER_ANON_BASE;
    assert(call==SYS_VMCTL&&m->SVMCTL_WHO==vmproc[5].vm_endpoint&&
        m->SVMCTL_PARAM==VMCTL_AMD64_VERIFY_USER_CACHE&&m->SVMCTL_VALUE==1);
    vir_bytes va=(vir_bytes)m->SVMCTL_PTROOT_V;
    if(typed_fixture){assert(va==base+VM_PAGE_SIZE&&m->SVMCTL_PTROOT==0x3000);++borrowed_verifications;return OK;}
    assert(((va==base||va==base+3*VM_PAGE_SIZE)&&m->SVMCTL_PTROOT==0x2000)||
        (va==base+2*VM_PAGE_SIZE&&m->SVMCTL_PTROOT==0x3000));
    ++borrowed_verifications;return OK;
}
static int pt_checkrange(void *pt,vir_bytes va,size_t size,int write)
{
    assert(size==VM_PAGE_SIZE);
    for(int s=0;s<NR_PROCS;s++) if(pt==&vmproc[s].vm_pt) {
        avl_t *a=&vmproc[s].vm_regions_avl;
        for(size_t i=0;i<a->n;i++) {
            struct vir_region *r=a->r[i];
            if(va>=r->vaddr&&va-r->vaddr<r->length) {
                if(!physblock_get(r,va-r->vaddr))return EFAULT;
                return !write||r->flags&VR_WRITABLE?OK:EACCES;
            }
        }
    }
    return EFAULT;
}
C
# The reference-list checks and fork metadata transaction are the original
# production implementations, not separate test reimplementations.
awk '/^#define PBF_INCACHE/{p=1} /^typedef struct vir_region/{p=0} p{print}' \
    "$root/minix/servers/vm/region.h" >> "$work/test.c"
awk '/^static unsigned boot_region_flags\(/{p=1}
    /^static int map_native_regions_add\(/{p=0}
    p{print}' "$root/minix/servers/vm/region.c" >> "$work/test.c"
awk '/^static int native_anon_holes_allowed\(/{p=1} p{print} p&&/^}/{exit}' \
    "$root/minix/servers/vm/region.c" >> "$work/test.c"
sed -n '/^enum vm_native_borrowed_kind {/,/^};/p; /^struct vm_native_borrowed_file_ref {/,/^};/p' \
    "$root/minix/servers/vm/region.h" >> "$work/test.c"
printf '%s\n' 'static int native_borrowed_file_slot(struct vir_region *,vir_bytes,struct vm_native_borrowed_file_ref *);' \
    'void map_fork_regions_discard(struct vmproc *);' >> "$work/test.c"
awk '/^int map_fork_regions_add\(/{p=1} p{print} p&&/^}/{exit}' \
    "$root/minix/servers/vm/region.c" >> "$work/test.c"
awk '/^int map_fork_regions_transfer\(/{p=1} p{print} p&&/^}/{exit}' \
    "$root/minix/servers/vm/region.c" >> "$work/test.c"
awk '/^void map_fork_regions_discard\(/{p=1} p{print} p&&/^}/{exit}' \
    "$root/minix/servers/vm/region.c" >> "$work/test.c"
sed -n '/^void map_exec_regions_reparent(/,/^}/p' "$root/minix/servers/vm/region.c" >> "$work/test.c"
sed -n '/^enum vm_native_predecessor_kind {/,/^};/p; /^struct vm_native_predecessor_page {/,/^};/p' "$root/minix/servers/vm/region.h" >> "$work/test.c"
printf 'const struct vmproc *\n' >> "$work/test.c"
sed -n '/^pt_native_retired_metadata_at(/,/^}/p' \
    "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$work/test.c"
awk '/^static int native_borrowed_file_slot\(/{n++;if(n==2)p=1} p{print} p&&/^}/{p=0} END{if(n!=2)exit 1}' \
    "$root/minix/servers/vm/region.c" >> "$work/test.c"
sed -n '/^int map_native_borrowed_file_inventory(/,/^}/p' "$root/minix/servers/vm/region.c" >> "$work/test.c"
sed -n '/^int map_native_predecessor_inventory(/,/^}/p' "$root/minix/servers/vm/region.c" >> "$work/test.c"
awk '/^#define NATIVE_RETIRED_JOURNAL_PAGES/{p=1} /^static int native_retired_journal_reserve\(/{p=0} p{print}' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$work/test.c"
sed -n '/^static int native_retired_journal_reserve(/,/^}/p; /^static int native_retired_journal_matches(/,/^}/p; /^static int native_retired_journal_release(/,/^}/p' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$work/test.c"
sed -n '/^struct pt64_exec_retirement_receipt_request {/,/^};/p' "$root/minix/servers/vm/arch/x86_64/pt64_vm_boot_image.h" >> "$work/test.c"
sed -n '/^static int native_retired_journal_counts(/,/^}/p; /^static int native_exec_receipt(/,/^}/p' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$work/test.c"
sed -n '/^static int pt_verify_native_predecessor_files(/,/^}/p; /^static int pt_native_predecessor_matches_exclusive(/,/^}/p' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$work/test.c"
sed -n '/^int pt_verify_native_borrowed_inventory(/,/^}/p' \
    "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$work/test.c"
awk '/^static int map_native_region_inventory\(/{p=1} p{print} p&&/^}/{exit}' \
    "$root/minix/servers/vm/region.c" >> "$work/test.c"
sed -n '/^int map_exec_fork_inventory(/,/^}/p' \
    "$root/minix/servers/vm/region.c" >> "$work/test.c"
awk '/^int map_retired_exec_inventory\(/{p=1} p{print} p&&/^}/{exit}' \
    "$root/minix/servers/vm/region.c" >> "$work/test.c"
awk '/^int map_boot_regions_check\(/{p=1} p{print} p&&/^}/{exit}' \
    "$root/minix/servers/vm/region.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static unsigned receipt_calls;
static int fixture_exec_receipt(message *m)
{
    const struct pt64_exec_retirement_receipt_request *req=m->SVMCTL_PTROOT_V;
    assert(m->SVMCTL_WHO==vmproc[6].vm_endpoint && !m->SVMCTL_PTROOT &&
        m->SVMCTL_VALUE==sizeof(*req));
    assert(req->transaction==7&&req->old_root==0xa000&&req->new_root==0xb000 &&
        req->resident_count==1&&req->owned_count==1&&!req->borrowed_count &&
        req->ack==receipt_calls);
    ++receipt_calls;
    return OK;
}
static void init(struct vmproc *p,int state)
{
    memset(p,0,sizeof(*p));p->vm_slot=(int)(p-vmproc);p->vm_pt.state=state;
    p->vm_endpoint=state==PT64_VM_SEALED?40+p->vm_slot:NONE;
    p->vm_flags=VMF_INUSE;
}
static void source_region(struct vmproc *p,vir_bytes va,size_t n,mem_type_t *mt,
    unsigned flags,phys_bytes pa,struct vm_pt64_user_page *children,
    unsigned prot,phys_bytes child_base)
{
    struct vir_region *r=region_new(p,va,n*VM_PAGE_SIZE,flags,mt);
    assert(r);region_insert(&p->vm_regions_avl,r);
    for(size_t i=0;i<n;i++) {
        struct phys_block *pb=pb_new(pa+i*VM_PAGE_SIZE);assert(pb);
        assert(pb_reference(pb,i*VM_PAGE_SIZE,r,mt));
        children[i]=(struct vm_pt64_user_page){va+i*VM_PAGE_SIZE,
            child_base+i*VM_PAGE_SIZE,prot};
    }
}
static void clear_source(struct vmproc *p)
{
    while(region_search_root(&p->vm_regions_avl)) {
        struct vir_region *r=region_search_root(&p->vm_regions_avl);
        region_remove(&p->vm_regions_avl,r->vaddr);assert(map_free(r)==OK);
    }
}
/* Positive ordinary metadata observations; the independent exclusive
 * inventory must continue refusing these otherwise valid file regions. */
static void check_borrowed_observation(void)
{
    struct vmproc *p=&vmproc[5],*old=&retired_execs[5].image;
    init(p,PT64_VM_SEALED);*old=*p;retired_execs[5].valid=1;
    int close_request=1;
    struct fdref fd={.fd=7,.refcount=3,.dev=9,.ino=8,.close_request=&close_request};
    struct fdref equivalent={.fd=8,.refcount=1,.dev=9,.ino=8,.close_request=&close_request};
    struct phys_block shared={.phys=0x2000,.refcount=4,.flags=PBF_INCACHE|PBF_NATIVE_CACHE};
    struct phys_block other={.phys=0x3000,.refcount=2,.flags=PBF_INCACHE|PBF_NATIVE_CACHE};
    struct phys_region *as[2]={NULL,NULL},*bs[1]={NULL},*cs[1]={NULL},*ds[1]={NULL};
    const vir_bytes base=MINIX_AMD64_USER_ANON_BASE;
    struct vir_region a={.parent=p,.vaddr=base,.length=2*VM_PAGE_SIZE,
        .def_memtype=&mem_type_mappedfile,.physblocks=as,.param.file={1,&fd,0,0,0}};
    struct vir_region b=a;b.vaddr=base+2*VM_PAGE_SIZE;b.length=VM_PAGE_SIZE;
    b.param.file.offset=VM_PAGE_SIZE;b.physblocks=bs;
    struct vir_region c=a;c.vaddr=base+3*VM_PAGE_SIZE;c.length=VM_PAGE_SIZE;c.physblocks=cs;
    struct vir_region d=c;d.parent=old;d.physblocks=ds;d.param.file.fdref=&equivalent;
    struct phys_region pa={.parent=&a,.ph=&shared,.memtype=&mem_type_mappedfile};
    struct phys_region pc={.parent=&c,.ph=&shared,.memtype=&mem_type_mappedfile};
    struct phys_region pd={.parent=&d,.ph=&shared,.memtype=&mem_type_mappedfile};
    struct phys_region pb={.parent=&b,.ph=&other,.memtype=&mem_type_mappedfile};
    pa.next_ph_list=&pc;pc.next_ph_list=&pd;shared.firstregion=&pa;other.firstregion=&pb;
    as[0]=&pa;bs[0]=&pb;cs[0]=&pc;ds[0]=&pd;
    region_insert(&p->vm_regions_avl,&a);region_insert(&p->vm_regions_avl,&b);
    region_insert(&p->vm_regions_avl,&c);region_insert(&old->vm_regions_avl,&d);
    p->vm_total=3*VM_PAGE_SIZE;old->vm_total=VM_PAGE_SIZE;
    struct vm_native_borrowed_file_ref refs[4];
    for(int cached=1;cached>=0;--cached) {
        size_t count=0;
        borrowed_verifications=0;
        assert(pt_verify_native_borrowed_inventory(p)==OK&&borrowed_verifications==3);
        assert(map_native_borrowed_file_inventory(p,NULL,&count,4)==OK&&count==4);
        assert(map_native_borrowed_file_inventory(p,refs,&count,4)==OK&&count==4);
        assert(refs[0].kind==VM_NATIVE_BORROWED_RESIDENT&&refs[0].va==base&&
            refs[0].file_offset==0&&refs[0].block==&shared&&refs[0].file==&fd);
        assert(refs[1].kind==VM_NATIVE_BORROWED_HOLE&&refs[1].va==base+VM_PAGE_SIZE&&
            refs[1].file_offset==VM_PAGE_SIZE&&!refs[1].block&&refs[1].file==&fd);
        assert(refs[2].kind==VM_NATIVE_BORROWED_RESIDENT&&refs[2].file_offset==VM_PAGE_SIZE&&
            refs[2].block==&other&&refs[2].file==&fd);
        assert(refs[3].kind==VM_NATIVE_BORROWED_RESIDENT&&refs[3].file_offset==0&&
            refs[3].block==&shared&&refs[3].file==&fd);
        assert(map_native_borrowed_file_inventory(old,refs,&count,4)==OK&&count==1&&
            refs[0].block==&shared&&refs[0].file==&equivalent);
        struct vm_pt64_user_page owned[1]={{base-VM_PAGE_SIZE,0x1000,VM_PT64_USER}};
        count=1;
        assert(map_native_region_inventory(p,owned,&count,1,1,1)==ENOTSUP&&count==1);
        borrowed_verifications=0;
        assert(map_exec_fork_inventory(p,owned,&count,1)==ENOTSUP&&count==1&&borrowed_verifications==3);
        assert(map_retired_exec_inventory(old,owned,&count,1,1)==ENOTSUP&&count==1);
        assert(shared.refcount==3+(unsigned)cached&&other.refcount==1+(unsigned)cached&&
            fd.refcount==3&&equivalent.refcount==1&&shared.firstregion==&pa&&pa.next_ph_list==&pc&&pc.next_ph_list==&pd);
        if(cached){shared.flags=other.flags=0;--shared.refcount;--other.refcount;}
    }
    retired_execs[5].valid=0;old->vm_regions_avl.n=0;pc.next_ph_list=NULL;
    --shared.refcount;--equivalent.refcount;
    size_t count=0;
    assert(map_native_borrowed_file_inventory(p,refs,&count,4)==OK&&count==4&&
        refs[0].block==&shared&&refs[3].block==&shared&&shared.refcount==2&&fd.refcount==3&&equivalent.refcount==0);
    memset(&p->vm_regions_avl,0,sizeof(p->vm_regions_avl));
    assert(map_native_borrowed_file_inventory(p,NULL,&count,0)==OK&&count==0);
    borrowed_verifications=0;
    assert(pt_verify_native_borrowed_inventory(p)==OK&&!borrowed_verifications);
}
static void check_typed_predecessor(void)
{
    struct vmproc *p=&vmproc[5],*old=&retired_execs[5].image;
    init(p,PT64_VM_SEALED);
    const vir_bytes base=MINIX_AMD64_USER_ANON_BASE;
    struct vm_pt64_user_page pinned,unused;
    source_region(p,base-VM_PAGE_SIZE,1,&boot_pinned_type,
        VR_BOOT_PINNED,0x1000,&pinned,VM_PT64_USER,0x1000);
    source_region(p,base,1,&mem_type_anon,VR_ANON|VR_WRITABLE,
        0x2000,&unused,VM_PT64_USER|VM_PT64_WRITE,0x2000);
    struct vm_native_predecessor_page exclusive[2];
    struct vm_pt64_user_page owned[2]={pinned};
    size_t nr=0,nowned=1;
    assert(map_native_predecessor_inventory(p,&pinned,1,exclusive,&nr,2)==OK&&nr==2);
    assert(pt_verify_native_predecessor_files(p,exclusive,nr)==OK);
    assert(map_exec_fork_inventory(p,owned,&nowned,2)==OK&&nowned==2);
    assert(pt_native_predecessor_matches_exclusive(exclusive,nr,owned,nowned)==OK);
    struct fdref fd={.fd=7,.refcount=1,.dev=9,.ino=8,.close_request=&unused};
    struct phys_block shared={.phys=0x3000,.refcount=2,.flags=PBF_INCACHE|PBF_NATIVE_CACHE};
    struct phys_block private={.phys=0x4000,.refcount=1};
    struct phys_region *slots[3]={0};
    struct vir_region file={.parent=p,.vaddr=base+VM_PAGE_SIZE,.length=3*VM_PAGE_SIZE,
        .flags=VR_WRITABLE,.def_memtype=&mem_type_mappedfile,.physblocks=slots,
        .param.file={1,&fd,0,0,0}};
    struct phys_region ro={.parent=&file,.ph=&shared,.memtype=&mem_type_mappedfile};
    struct phys_region rw={.parent=&file,.ph=&private,.memtype=&mem_type_anon,
        .offset=VM_PAGE_SIZE};
    shared.firstregion=&ro;private.firstregion=&rw;slots[0]=&ro;slots[1]=&rw;
    region_insert(&p->vm_regions_avl,&file);p->vm_total+=2*VM_PAGE_SIZE;
    struct vm_native_predecessor_page before[5],after[5];
    size_t count=0;
    assert(map_native_predecessor_inventory(p,&pinned,1,NULL,&count,5)==OK&&count==5);
    assert(map_native_predecessor_inventory(p,&pinned,1,before,&count,5)==OK&&count==5);
    assert(before[0].kind==VM_NATIVE_PREDECESSOR_PINNED&&before[0].phys==0x1000);
    assert(before[1].kind==VM_NATIVE_PREDECESSOR_ANON&&before[1].phys==0x2000);
    assert(before[2].kind==VM_NATIVE_PREDECESSOR_BORROWED&&before[2].phys==0x3000&&
        before[2].prot==VM_PT64_USER&&before[2].dev==9&&before[2].ino==8&&before[2].file_offset==0);
    assert(before[3].kind==VM_NATIVE_PREDECESSOR_PRIVATE_COW&&before[3].phys==0x4000&&
        before[3].prot==(VM_PT64_USER|VM_PT64_WRITE)&&before[3].file_offset==VM_PAGE_SIZE);
    assert(before[4].kind==VM_NATIVE_PREDECESSOR_FILE_HOLE&&!before[4].phys&&
        !before[4].prot&&before[4].file_offset==2*VM_PAGE_SIZE);
    typed_fixture=1;borrowed_verifications=0;
    assert(pt_verify_native_predecessor_files(p,before,count)==OK&&borrowed_verifications==1);
    typed_fixture=0;
    assert(native_retired_journal_reserve(5,p->vm_endpoint,0x9000,before,count)==OK);
    assert(native_retired_journal_release(5)==OK); /* unstaged rollback */
    assert(native_retired_journal_reserve(5,p->vm_endpoint,0x9000,before,count)==OK);
    struct vmproc *other=&vmproc[6],*other_old=&retired_execs[6].image;
    init(other,PT64_VM_SEALED);
    struct vm_pt64_user_page other_pin;
    source_region(other,base-2*VM_PAGE_SIZE,1,&boot_pinned_type,
        VR_BOOT_PINNED,0x10000,&other_pin,VM_PT64_USER,0x10000);
    struct vm_native_predecessor_page other_pages[1];
    size_t other_count=0;
    assert(map_native_predecessor_inventory(other,&other_pin,1,other_pages,&other_count,1)==OK&&other_count==1);
    assert(native_retired_journal_reserve(6,other->vm_endpoint,0xa000,other_pages,other_count)==OK);
    *other_old=*other;
    other_old->vm_regions_avl.r[0]->parent=other_old;
    other->vm_regions_avl.n=0;retired_execs[6].valid=1;
    *old=*p;
    for(size_t i=0;i<old->vm_regions_avl.n;i++)old->vm_regions_avl.r[i]->parent=old;
    p->vm_regions_avl.n=0;retired_execs[5].valid=1;
    assert(map_native_predecessor_inventory(old,&pinned,1,after,&count,5)==OK&&count==5);
    assert(native_retired_journal_matches(5,old->vm_endpoint,0x9000,after,count)==OK);
    for(size_t i=0;i<count;i++) {
        assert(before[i].kind==after[i].kind&&before[i].va==after[i].va&&
            before[i].phys==after[i].phys&&before[i].prot==after[i].prot&&
            before[i].dev==after[i].dev&&before[i].ino==after[i].ino&&
            before[i].file_offset==after[i].file_offset);
    }
    assert(shared.refcount==2&&private.refcount==1&&fd.refcount==1);
    assert(native_retired_journal_release(5)==OK);
    assert(map_native_predecessor_inventory(other_old,&other_pin,1,other_pages,&other_count,1)==OK);
    assert(native_retired_journal_matches(6,other_old->vm_endpoint,0xa000,other_pages,other_count)==OK);
    retired_execs[6].journal_transaction=7;retired_execs[6].journal_new_root=0xb000;
    receipt_calls=0;
    assert(native_exec_receipt(&retired_execs[6],0xb000,0)==OK);
    assert(native_exec_receipt(&retired_execs[6],0xb000,1)==OK&&receipt_calls==2);
    assert(native_retired_journal_release(6)==OK);
    assert(!retired_execs[6].journal_transaction&&!retired_execs[6].journal_new_root);
    *other=*other_old;retired_execs[6].valid=0;other->vm_regions_avl.r[0]->parent=other;
    clear_source(other);
    *p=*old;retired_execs[5].valid=0;
    for(size_t i=0;i<p->vm_regions_avl.n;i++)p->vm_regions_avl.r[i]->parent=p;
    p->vm_regions_avl.n=2;p->vm_total-=2*VM_PAGE_SIZE;
    clear_source(p);assert(!live);
}
static void check_journal_capacity(void)
{
    const size_t n=PT64_BOOT_BIND_PAGES;
    struct vm_native_predecessor_page pages[PT64_BOOT_BIND_PAGES];
    for (int slot=2;slot<=6;++slot) {
        init(&vmproc[slot],PT64_VM_SEALED);
        memset(&retired_execs[slot],0,sizeof(retired_execs[slot]));
        for (size_t i=0;i<n;++i)
            pages[i]=(struct vm_native_predecessor_page){.va=MINIX_AMD64_USER_ANON_BASE+i*VM_PAGE_SIZE,
                .phys=(slot*n+i+1)*VM_PAGE_SIZE,.kind=VM_NATIVE_PREDECESSOR_ANON,
                .prot=VM_PT64_USER|VM_PT64_WRITE};
        assert(native_retired_journal_reserve(slot,vmproc[slot].vm_endpoint,
            (slot+1)*VM_PAGE_SIZE,pages,n)==(slot==6?ENOMEM:OK));
    }
    assert(!retired_execs[6].journal_count);
    assert(native_retired_journal_release(3)==OK);
    assert(native_retired_journal_reserve(6,vmproc[6].vm_endpoint,7*VM_PAGE_SIZE,pages,n)==OK);
    for (int slot=2;slot<=6;++slot) if(slot!=3)
        assert(native_retired_journal_release(slot)==OK);
    for (size_t i=0;i<NATIVE_RETIRED_JOURNAL_PAGES;++i)
        assert(!retired_journal_owner[i]);
    puts("PASS: bounded ordinary journal capacity, allocation failure and reuse");
}
int main(void)
{
    struct vmproc *parent=&vmproc[2],*child=&vmproc[3],*grand=&vmproc[4];
    struct vm_pt64_user_page child_pages[5],grand_pages[5];
    const vir_bytes base=MINIX_AMD64_USER_ANON_BASE;
    init(parent,PT64_VM_SEALED);
    source_region(parent,base-2*VM_PAGE_SIZE,1,&boot_pinned_type,
        VR_BOOT_PINNED|VR_BOOT_EXEC,0x10000,child_pages,VM_PT64_USER|VM_PT64_EXEC,0x30000);
    source_region(parent,base,2,&mem_type_anon,VR_ANON|VR_WRITABLE,
        0x20000,child_pages+1,VM_PT64_USER|VM_PT64_WRITE,0x40000);
    source_region(parent,base+2*VM_PAGE_SIZE,2,&mem_type_anon,VR_ANON|VR_WRITABLE,
        0x22000,child_pages+3,VM_PT64_USER|VM_PT64_WRITE,0x42000);
    unsigned source_live=live;
    struct vmproc source=*parent;
    init(child,PT64_VM_INACTIVE);allocs=0;
    assert(map_fork_regions_add(parent,child,child_pages,5)==OK);
    const unsigned prep_allocs=allocs;
    assert(child->vm_regions_avl.n==3&&child->vm_total==5*VM_PAGE_SIZE);
    for(size_t i=0;i<3;i++) {
        struct vir_region *r=child->vm_regions_avl.r[i],*old=parent->vm_regions_avl.r[i];
        assert(r->vaddr==old->vaddr&&r->length==old->length&&r->def_memtype==&boot_pinned_type);
        assert(!!(r->flags&VR_BOOT_FORK_ANON)==(i!=0));
    }
    child->vm_pt.state=PT64_VM_SEALED;child->vm_endpoint=43;
    assert(map_boot_regions_check(child,child_pages,5)==OK);
    for(size_t i=0;i<5;i++){grand_pages[i]=child_pages[i];grand_pages[i].phys+=0x20000;}
    init(grand,PT64_VM_INACTIVE);
    assert(map_fork_regions_add(child,grand,grand_pages,5)==OK);
    assert(grand->vm_regions_avl.n==3);
    for(size_t i=0;i<3;i++) {
        struct vir_region *r=grand->vm_regions_avl.r[i],*old=child->vm_regions_avl.r[i];
        assert(r->flags==old->flags&&r->vaddr==old->vaddr&&r->length==old->length);
    }
    grand->vm_pt.state=PT64_VM_SEALED;grand->vm_endpoint=44;
    assert(map_boot_regions_check(grand,grand_pages,5)==OK);
    struct vm_pt64_user_page retired[PT64_BOOT_BIND_PAGES];
    size_t nr=5;
    memcpy(retired,grand_pages,sizeof(grand_pages));
    assert(map_retired_exec_inventory(grand,retired,&nr,PT64_BOOT_BIND_PAGES,0)==OK && nr==5);
    for(size_t i=0;i<nr;i++) {
        assert(retired[i].va==grand_pages[i].va&&retired[i].phys==grand_pages[i].phys&&
            retired[i].prot==grand_pages[i].prot);
    }
    grand->vm_pt.state=child->vm_pt.state=PT64_VM_INACTIVE;
    map_boot_regions_clear(grand);map_boot_regions_clear(child);
    assert(live==source_live&&!memcmp(parent,&source,sizeof(source)));

    /* Ordinary memory-allocation failures at every stage of preparation. */
    for(unsigned n=1;n<=prep_allocs;n++) {
        init(child,PT64_VM_INACTIVE);child->vm_total_max=123;
        allocs=0;fail_at=n;
        assert(map_fork_regions_add(parent,child,child_pages,5)==ENOMEM);
        assert(live==source_live&&child->vm_total==0&&child->vm_total_max==123&&
            !child->vm_regions_avl.n&&!memcmp(parent,&source,sizeof(source)));
    }
    fail_at=0;
    /* Exercise publication and rollback from every normal transfer
     * failure. Each copied payload is owned either by a construction
     * leaf or by its exact ordinary region reference, never both. */
    for(unsigned fail=0;fail<=4;fail++) {
        init(child,PT64_VM_INACTIVE);
        assert(map_fork_regions_add(parent,child,child_pages,5)==OK);
        struct pt64_vm_boot_page copied[5],retained[5];
        for(size_t i=0;i<5;i++) {
            copied[i]=(struct pt64_vm_boot_page){child_pages[i].va,child_pages[i].phys,child_pages[i].prot};
            child->vm_pt.pt_tree.pages[i]=copied[i];
            child->vm_pt.pt_tree.present[i]=1;
        }
        tracking_tree=&child->vm_pt.pt_tree;track_owners=1;
        memset(released_frames,0,sizeof(released_frames));
        transfers=0;fail_transfer=fail;
        size_t remain=0;
        int r=map_fork_regions_transfer(child,copied,5,retained,&remain);
        assert(r==(fail?ENOMEM:OK));
        assert(remain==(fail?6-fail:1));
        size_t ri=0;
        for(size_t i=0;i<5;i++) {
            struct phys_region *pr=NULL;
            assert(map_lookup(child,copied[i].va,&pr)&&pr);
            if(tracking_tree->present[i]) {
                assert(retained[ri++].phys==copied[i].phys&&pr->memtype==&boot_pinned_type);
            } else assert(pr->memtype==&mem_type_anon);
        }
        assert(ri==remain);
        if(!fail) {
            assert(child->vm_regions_avl.r[1]->def_memtype==&mem_type_anon&&
                child->vm_regions_avl.r[2]->def_memtype==&mem_type_anon&&
                child->vm_regions_avl.r[1]->flags==(VR_ANON|VR_WRITABLE));
            child->vm_pt.state=PT64_VM_SEALED;child->vm_endpoint=43;
            nr=remain;
            retired[0]=(struct vm_pt64_user_page){retained[0].va,retained[0].phys,retained[0].prot};
            assert(map_retired_exec_inventory(child,retired,&nr,PT64_BOOT_BIND_PAGES,1)==OK&&nr==5);
            for(size_t i=0;i<nr;i++) assert(retired[i].phys==copied[i].phys&&retired[i].va==copied[i].va);
            /* A repeated fork now sees ordinary anonymous regions, not
             * inherited pinned leaves with ambiguous physical ownership. */
            init(grand,PT64_VM_INACTIVE);
            assert(map_fork_regions_add(child,grand,grand_pages,5)==OK);
            assert(grand->vm_regions_avl.n==3&&(grand->vm_regions_avl.r[1]->flags&VR_BOOT_FORK_ANON));
            map_boot_regions_clear(grand);
            child->vm_pt.state=PT64_VM_INACTIVE;
        }
        /* Kernel commit failure (or retired committed image) drops
         * ordinary references, then the retained construction leaves. */
        map_fork_regions_discard(child);
        for(size_t j=0;j<remain;j++) {
            size_t i=0;while(i<5&&tracking_tree->pages[i].phys!=retained[j].phys)++i;
            assert(i<5&&tracking_tree->present[i]&&!released_frames[i]);
            tracking_tree->present[i]=0;++released_frames[i];
        }
        for(size_t i=0;i<5;i++) assert(released_frames[i]==1&&!tracking_tree->present[i]);
        track_owners=0;
        assert(live==source_live&&!memcmp(parent,&source,sizeof(source)));
    }
    clear_source(parent);assert(!live);

    /* A normal sparse anonymous region has a resident middle page and
     * NULL slots on both sides; a separate region is entirely unbacked.
     * Only the two resident payload leaves count toward either inventory. */
    init(parent,PT64_VM_SEALED);
    source_region(parent,base-2*VM_PAGE_SIZE,1,&boot_pinned_type,
        VR_BOOT_PINNED|VR_BOOT_EXEC,0x10000,child_pages,VM_PT64_USER|VM_PT64_EXEC,0x30000);
    struct vir_region *sparse=region_new(parent,base,3*VM_PAGE_SIZE,
        VR_ANON|VR_WRITABLE,&mem_type_anon);
    assert(sparse);region_insert(&parent->vm_regions_avl,sparse);
    assert(pb_reference(pb_new(0x20000),VM_PAGE_SIZE,sparse,&mem_type_anon));
    child_pages[1]=(struct vm_pt64_user_page){base+VM_PAGE_SIZE,0x40000,VM_PT64_USER|VM_PT64_WRITE};
    struct vir_region *empty=region_new(parent,base+3*VM_PAGE_SIZE,2*VM_PAGE_SIZE,
        VR_ANON|VR_WRITABLE,&mem_type_anon);
    assert(empty);region_insert(&parent->vm_regions_avl,empty);
    source=*parent;source_live=live;
    nr=1;retired[0]=(struct vm_pt64_user_page){child_pages[0].va,0x10000,child_pages[0].prot};
    assert(map_native_region_inventory(parent,retired,&nr,2,1,1)==OK&&nr==2);
    assert(retired[1].va==base+VM_PAGE_SIZE&&retired[1].phys==0x20000);
    for(unsigned iteration=0;iteration<32;iteration++) {
        init(child,PT64_VM_INACTIVE);
        assert(map_fork_regions_add(parent,child,child_pages,2)==OK);
        assert(child->vm_regions_avl.n==3&&child->vm_total==2*VM_PAGE_SIZE);
        struct vir_region *copy=child->vm_regions_avl.r[1],*entire=child->vm_regions_avl.r[2];
        assert(copy->length==3*VM_PAGE_SIZE&&physblock_get(copy,VM_PAGE_SIZE)&&
            !physblock_get(copy,0)&&!physblock_get(copy,2*VM_PAGE_SIZE));
        assert(entire->length==2*VM_PAGE_SIZE&&!physblock_get(entire,0)&&
            !physblock_get(entire,VM_PAGE_SIZE));
        struct pt64_vm_boot_page copied[2],retained[2];
        for(size_t i=0;i<2;i++) {
            copied[i]=(struct pt64_vm_boot_page){child_pages[i].va,child_pages[i].phys,child_pages[i].prot};
            child->vm_pt.pt_tree.pages[i]=copied[i];
            child->vm_pt.pt_tree.present[i]=1;
        }
        tracking_tree=&child->vm_pt.pt_tree;track_owners=1;
        memset(released_frames,0,sizeof(released_frames));fail_transfer=0;transfers=0;
        size_t remain=0;
        assert(map_fork_regions_transfer(child,copied,2,retained,&remain)==OK&&remain==1);
        assert(copy->def_memtype==&mem_type_anon&&entire->def_memtype==&mem_type_anon);
        child->vm_pt.state=PT64_VM_SEALED;child->vm_endpoint=43;
        nr=1;retired[0]=(struct vm_pt64_user_page){retained[0].va,retained[0].phys,retained[0].prot};
        assert(map_native_region_inventory(child,retired,&nr,2,1,1)==OK&&nr==2);
        nr=1;retired[0]=(struct vm_pt64_user_page){retained[0].va,retained[0].phys,retained[0].prot};
        assert(map_retired_exec_inventory(child,retired,&nr,2,1)==OK&&nr==2);
        assert(retired[1].va==base+VM_PAGE_SIZE&&retired[1].phys==copied[1].phys);
        for(size_t i=0;i<2;i++) {grand_pages[i]=child_pages[i];grand_pages[i].phys+=0x20000;}
        init(grand,PT64_VM_INACTIVE);
        assert(map_fork_regions_add(child,grand,grand_pages,2)==OK);
        assert(grand->vm_regions_avl.n==3&&grand->vm_total==2*VM_PAGE_SIZE);
        assert(!physblock_get(grand->vm_regions_avl.r[1],0)&&!physblock_get(grand->vm_regions_avl.r[2],0));
        map_boot_regions_clear(grand);
        child->vm_pt.state=PT64_VM_INACTIVE;
        map_fork_regions_discard(child);
        assert(released_frames[1]==1&&!tracking_tree->present[1]&&!released_frames[0]&&tracking_tree->present[0]);
        tracking_tree->present[0]=0;++released_frames[0];track_owners=0;
        assert(live==source_live&&!memcmp(parent,&source,sizeof(source)));
    }
    clear_source(parent);assert(!live);
    /* Native detached fork: one private map has a clean borrowed page,
     * a hole and a modified COW page; a read-only shared region needs
     * no copied leaf. Child descriptor ownership remains independent. */
    init(parent,PT64_VM_SEALED);
    source_region(parent,base-2*VM_PAGE_SIZE,1,&boot_pinned_type,
        VR_BOOT_PINNED|VR_BOOT_EXEC,0x10000,child_pages,VM_PT64_USER|VM_PT64_EXEC,0x30000);
    int close_request=0;
    struct fdref fd={.fd=7,.refcount=2,.dev=9,.ino=8,.close_request=&close_request};
    struct vir_region *file=region_new(parent,base,3*VM_PAGE_SIZE,VR_WRITABLE,&mem_type_mappedfile);
    assert(file);file->param.file.inited=1;file->param.file.fdref=&fd;region_insert(&parent->vm_regions_avl,file);
    assert(pb_reference(pb_new(0x20000),0,file,&mem_type_mappedfile));
    assert(pb_reference(pb_new(0x22000),2*VM_PAGE_SIZE,file,&mem_type_anon));
    struct vir_region *shared=region_new(parent,base+3*VM_PAGE_SIZE,VM_PAGE_SIZE,0,&mem_type_mappedfile);
    assert(shared);shared->param.file.inited=1;shared->param.file.fdref=&fd;shared->param.file.shared=1;
    shared->param.file.offset=3*VM_PAGE_SIZE;region_insert(&parent->vm_regions_avl,shared);
    assert(pb_reference(pb_new(0x23000),0,shared,&mem_type_mappedfile));
    child_pages[1]=(struct vm_pt64_user_page){base+2*VM_PAGE_SIZE,0x42000,VM_PT64_USER|VM_PT64_WRITE};
    /* The old process's metadata moves to its retired record at exec.
     * Reparenting must not transfer file references or private frames. */
    struct vmproc retired_copy=*parent;
    struct phys_region *borrowed_page=physblock_get(file,0),*cow_page=physblock_get(file,2*VM_PAGE_SIZE);
    map_exec_regions_reparent(&retired_copy);
    assert(file->parent==&retired_copy && shared->parent==&retired_copy && fd.refcount==2);
    assert(borrowed_page->parent==file && cow_page->parent==file && !physblock_get(file,VM_PAGE_SIZE));
    map_exec_regions_reparent(parent);
    assert(file->parent==parent && shared->parent==parent && fd.refcount==2);
    source_live=live;
    for (unsigned iteration=0;iteration<32;iteration++) {
        init(child,PT64_VM_INACTIVE);
        assert(map_fork_regions_add(parent,child,child_pages,2)==OK && fd.refcount==4);
        struct vir_region *private_child=child->vm_regions_avl.r[1],*shared_child=child->vm_regions_avl.r[2];
        assert(private_child->def_memtype==&mem_type_mappedfile && !private_child->param.file.shared);
        assert(shared_child->def_memtype==&mem_type_mappedfile && shared_child->param.file.shared);
        assert(!physblock_get(private_child,0) && !physblock_get(private_child,VM_PAGE_SIZE));
        assert(physblock_get(private_child,2*VM_PAGE_SIZE)->memtype==&boot_pinned_type);
        assert(!physblock_get(shared_child,0));
        struct pt64_vm_boot_page copied[2],retained[2];
        for(size_t j=0;j<2;j++) {
            copied[j]=(struct pt64_vm_boot_page){child_pages[j].va,child_pages[j].phys,child_pages[j].prot};
            child->vm_pt.pt_tree.pages[j]=copied[j];child->vm_pt.pt_tree.present[j]=1;
        }
        tracking_tree=&child->vm_pt.pt_tree;track_owners=1;
        memset(released_frames,0,sizeof(released_frames));fail_transfer=0;transfers=0;
        size_t remain=0;
        assert(map_fork_regions_transfer(child,copied,2,retained,&remain)==OK && remain==1);
        assert(private_child->def_memtype==&mem_type_mappedfile &&
            physblock_get(private_child,2*VM_PAGE_SIZE)->memtype==&mem_type_anon);
        assert(fd.refcount==4 && !physblock_get(shared_child,0));
        map_fork_regions_discard(child);
        assert(fd.refcount==2 && !released_frames[0] && released_frames[1]==1 && live==source_live);
        track_owners=0;
    }
    clear_source(parent);assert(!live && fd.refcount==0);
    puts("PASS: native file fork and exec reparent preserve descriptor modes, lazy slots and independent COW payload retirement (32 lifecycles)");
    for(unsigned i=0;i<64;i++) check_borrowed_observation();
    for(unsigned i=0;i<64;i++) check_typed_predecessor();
    puts("PASS: typed ordinary predecessor metadata and durable reservation/rollback/reuse (64 lifecycles)");
    check_journal_capacity();
    puts("PASS: 64 ordinary borrowed-file metadata observations, exact live verification and unchanged exclusive admission");
    puts("PASS: sparse anonymous topology, fork/retirement inventory and exact resident owner transfer (32 lifecycles)");
    printf("PASS: native fork preserves independent region boundaries, anonymous provenance and repeated fork (%u allocation rollback stages)\n",prep_allocs);
    puts("PASS: native fork copied anon owner transfer, mixed rollback and single-owner retirement (5 transactions)");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=c17 -Wall -Wextra -Werror -O2 $flags "$work/test.c" -o "$work/test"
    "$work/test"
done
