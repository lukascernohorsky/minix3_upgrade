/* Initial kernel-owned VM root. Only the kernel has a supervisor alias
 * for these page tables. Never treat a physical root as a VM pointer. */
#define _SYSTEM 1
#include <minix/com.h>
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <errno.h>
#include <sys/param.h>
#include <string.h>
#include "proto.h"
#include "glo.h"
#include "pt64_vm_range.h"
#include "pt64_vm_arena.h"
#include "cache.h"

static int native_pt_target(pt_t *, endpoint_t *, phys_bytes *);

int
pt_checkrange(pt_t *pt, vir_bytes va, size_t bytes, int write)
{
    if (!pt || !va || !bytes || (write!=0 && write!=1) ||
        va>=kernel_boot_info.user_end || bytes>kernel_boot_info.user_end-va)
        return EINVAL;
    const vir_bytes mask=VM_PAGE_SIZE-1;
    vir_bytes page=va&~mask, last=(va+bytes-1)&~mask;
    if (pt->state==PT64_VM_INACTIVE)
        return pt64_vm_check(pt,page,last-page+VM_PAGE_SIZE,write);
    endpoint_t endpoint;
    phys_bytes root;
    int r=native_pt_target(pt,&endpoint,&root);
    if (r!=OK) return r;
    for (;;) {
        message m;
        memset(&m,0,sizeof(m));
        m.SVMCTL_WHO=endpoint;
        m.SVMCTL_PARAM=VMCTL_AMD64_CHECK_PAGE;
        m.SVMCTL_PTROOT=root;
        m.SVMCTL_PTROOT_V=(void *)page;
        m.SVMCTL_VALUE=write;
        int r=_kernel_call(SYS_VMCTL,&m);
        if (r!=OK || page==last) return r;
        page+=VM_PAGE_SIZE;
    }
}

int
pt_writable(struct vmproc *vmp, vir_bytes va)
{
    return vmp && pt_checkrange(&vmp->vm_pt,va,1,1)==OK;
}

int
vm_addrok(void *va, int write)
{
    return pt_checkrange(&vmproc[VM_PROC_NR].vm_pt,(vir_bytes)va,1,write)==OK;
}

void
pt_init(void)
{
    struct vmproc *self=&vmproc[VM_PROC_NR];
    vmctl_pdbr_t root=0;
    if (self->vm_slot!=VM_PROC_NR || self->vm_endpoint!=VM_PROC_NR ||
        !(self->vm_flags&VMF_INUSE) || self->vm_pt.state!=PT64_VM_EMPTY ||
        !self->vm_boot || self->vm_boot->proc_nr!=VM_PROC_NR ||
        sys_vmctl_get_pdbr(SELF,&root)!=OK || !root ||
        (root&(VM_PAGE_SIZE-1)) || root>=MINIX_AMD64_BOOT_ALLOC_LIMIT)
        panic("VM: invalid initial page table");
    for (int i=0;i<kernel_boot_info.mmap_size;i++) {
        const struct minix_amd64_boot_memory *m=&kernel_boot_info.memmap[i];
        if (root>=m->mm_base_addr && root-m->mm_base_addr<m->mm_length)
            panic("VM: initial page table in allocator");
    }
    self->vm_pt.pt_tree.root.phys=root;
    self->vm_pt.state=PT64_VM_KERNEL_OWNED;
    if (!vm_addrok(&root,1) || !vm_addrok((void *)pt_init,0) ||
        vm_addrok((void *)pt_init,1))
        panic("VM: invalid initial stack or code mapping");
}

/* No slab allocation while mapping the slab allocator itself. Keep one
 * owner record per page and retire the mapping before returning frames. */
#define SELF_PAGES (100u*1024u*1024u/VM_PAGE_SIZE)
static phys_bytes backing[SELF_PAGES];
static int self_pages;

static int
self_update(int param, vir_bytes va, phys_bytes pa, int pages)
{
    message m;
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=SELF;
    m.SVMCTL_PARAM=param;
    m.SVMCTL_PTROOT_V=(void *)va;
    m.SVMCTL_PTROOT=pa;
    m.SVMCTL_VALUE=pages;
    return _kernel_call(SYS_VMCTL,&m);
}

/* The initial VM image owns its data and BSS, but pages after _end
 * were not loaded. Grow its actual libc heap through the same authoritative
 * kernel interface as slab mappings. This bounded bootstrap heap is separate
 * from the allocator's mmap arena; backing records never need malloc. */
#define BOOT_HEAP_PAGES (64u*1024u*1024u/VM_PAGE_SIZE)
static phys_bytes heap_backing[BOOT_HEAP_PAGES];
static size_t heap_pages;

static void
heap_retire(size_t keep)
{
    while (heap_pages>keep) {
        size_t i=heap_pages-1;
        phys_bytes pa=heap_backing[i];
        vir_bytes va=VM_OWN_HEAPBASE+i*VM_PAGE_SIZE;
        if (!pa || self_update(VMCTL_AMD64_UNMAP_SELF,va,pa,1)!=OK)
            panic("VM: heap unmap rejected");
        heap_backing[i]=0;
        heap_pages--;
        self_pages--;
        free_mem(pa/VM_PAGE_SIZE,1);
    }
}

int
vm_native_heap_brk(vir_bytes addr)
{
    const vir_bytes base=VM_OWN_HEAPBASE;
    if (vmproc[VM_PROC_NR].vm_pt.state!=PT64_VM_KERNEL_OWNED ||
        base<VM_OWN_HEAPSTART || VM_OWN_MMAPBASE<base ||
        VM_OWN_MMAPTOP>kernel_boot_info.user_sp ||
        addr<VM_OWN_HEAPSTART || addr>VM_OWN_MMAPBASE)
        return EINVAL;
    size_t wanted=addr<=base ? 0 : (addr-base-1)/VM_PAGE_SIZE+1;
    if (wanted>BOOT_HEAP_PAGES) return ENOMEM;
    const size_t old=heap_pages;
    while (heap_pages<wanted) {
        phys_clicks frame=alloc_vm_self(1);
        if (frame==NO_MEM) {
            heap_retire(old);
            return ENOMEM;
        }
        phys_bytes pa=frame*VM_PAGE_SIZE;
        vir_bytes va=base+heap_pages*VM_PAGE_SIZE;
        int r=self_update(VMCTL_AMD64_MAP_SELF,va,pa,1);
        if (r!=OK) {
            free_mem(frame,1);
            heap_retire(old);
            return r;
        }
        memset((void *)va,0,VM_PAGE_SIZE);
        heap_backing[heap_pages++]=pa;
        self_pages++;
    }
    heap_retire(wanted);
    return OK;
}

void *
vm_mappages(phys_bytes pa, int pages)
{
    if (pages<1 || pages>1024 || !pa || (pa&(VM_PAGE_SIZE-1)) ||
        vmproc[VM_PROC_NR].vm_pt.state!=PT64_VM_KERNEL_OWNED ||
        VM_OWN_MMAPTOP>kernel_boot_info.user_sp) return NULL;
    size_t run=0;
    for (size_t i=0;i<SELF_PAGES;i++) {
        run=backing[i] ? 0 : run+1;
        if (run!=(size_t)pages) continue;
        size_t start=i+1-run;
        vir_bytes va=VM_OWN_MMAPBASE+start*VM_PAGE_SIZE;
        if (self_update(VMCTL_AMD64_MAP_SELF,va,pa,pages)!=OK) return NULL;
        for (size_t j=0;j<run;j++) backing[start+j]=pa+j*VM_PAGE_SIZE;
        self_pages+=pages;
        return (void *)va;
    }
    return NULL;
}

void *
vm_allocpages(phys_bytes *out, int cat, int pages)
{
    if (!out || cat<0 || cat>=VMP_CATEGORIES) return NULL;
    phys_clicks base=alloc_vm_self(pages);
    if (base==NO_MEM) return NULL;
    phys_bytes pa=base*VM_PAGE_SIZE;
    void *ptr=vm_mappages(pa,pages);
    if (!ptr) {
        free_mem(base,pages);
        return NULL;
    }
    memset(ptr,0,(size_t)pages*VM_PAGE_SIZE);
    *out=pa;
    return ptr;
}

void *
vm_allocpage(phys_bytes *out, int cat)
{
    return vm_allocpages(out,cat,1);
}

static phys_bytes
detach_pages(vir_bytes va, int pages)
{
    if (pages<1 || pages>1024 || va<VM_OWN_MMAPBASE || va>=VM_OWN_MMAPTOP ||
        (va&(VM_PAGE_SIZE-1)) || (size_t)pages>(VM_OWN_MMAPTOP-va)/VM_PAGE_SIZE)
        panic("VM: invalid self unmap");
    size_t start=(va-VM_OWN_MMAPBASE)/VM_PAGE_SIZE;
    phys_bytes pa=backing[start];
    for (int i=0;i<pages;i++)
        if (!pa || backing[start+i]!=pa+(size_t)i*VM_PAGE_SIZE)
            panic("VM: inconsistent self mapping");
    if (self_update(VMCTL_AMD64_UNMAP_SELF,va,pa,pages)!=OK)
        panic("VM: self unmap rejected");
    memset(&backing[start],0,(size_t)pages*sizeof(backing[0]));
    self_pages-=pages;
    return pa;
}

void
vm_freepages(vir_bytes va, int pages)
{
    phys_bytes pa=detach_pages(va,pages);
    free_mem(pa/VM_PAGE_SIZE,pages);
}

int
get_vm_self_pages(void)
{
    return self_pages;
}

/* Keep allocator callback storage stable when VM moves a vmproc. The
 * service owns the mapping descriptors, not the physical payload frames.
 * Only detached, empty tables can be destroyed by this path. */
#define TABLE_PAGES 64
#define WRITE_PAGES 1024
struct private_pt {
    struct pt64_vm_arena arena;
    unsigned char used[TABLE_PAGES];
    phys_bytes kernel_root;
    endpoint_t kernel_endpoint;
    int fork_root;
};
static struct private_pt roots[VMP_NR];

static struct private_pt *
private_slot(pt_t *pt)
{
    if (!pt || (pt->state!=PT64_VM_INACTIVE && pt->state!=PT64_VM_SEALED))
        return NULL;
    for (size_t i=0;i<VMP_NR;i++) {
        struct pt64_vm_arena *a=&roots[i].arena;
        if (pt->pt_tree.opaque==a && a->pages && a->base==pt->pt_tree.root.phys &&
            a->words==pt->pt_tree.root.words) return &roots[i];
    }
    return NULL;
}

/* The VM's private construction tree is not the active kernel root.
 * Query only the exact admitted process and recorded kernel root.
 * No table alias or physical frame is returned by the query. */
static int
native_pt_target(pt_t *pt, endpoint_t *endpoint, phys_bytes *root)
{
    if (pt==&vmproc[VM_PROC_NR].vm_pt && pt->state==PT64_VM_KERNEL_OWNED) {
        *endpoint=SELF;
        *root=pt->pt_tree.root.phys;
        return *root ? OK : EBUSY;
    }
    if (pt->state!=PT64_VM_SEALED) return EBUSY;
    struct private_pt *slot=private_slot(pt);
    if (!slot || !slot->kernel_root || slot->kernel_endpoint==NONE)
        return EBUSY;
    for (int i=0;i<VMP_NR;i++) {
        struct vmproc *vmp=&vmproc[i];
        if (pt!=&vmp->vm_pt) continue;
        if (!(vmp->vm_flags&VMF_INUSE) || (vmp->vm_flags&VMF_EXITING) ||
            vmp->vm_slot!=i || vmp->vm_endpoint!=slot->kernel_endpoint ||
            (i<NR_BOOT_MODULES ? (!vmp->vm_boot || vmp->vm_boot->proc_nr!=i ||
             vmp->vm_boot->endpoint!=vmp->vm_endpoint) : vmp->vm_boot!=NULL))
            return EBUSY;
        *endpoint=slot->kernel_endpoint;
        *root=slot->kernel_root;
        return OK;
    }
    return EBUSY;
}

/* Back boot-service heap growth with real private frames. Its initial reserve
 * stays pinned; extension pages are independently retired before free. */
#define SERVICE_HEAP_PAGES (MINIX_AMD64_BOOT_HEAP_GROWTH/VM_PAGE_SIZE)
static phys_bytes boot_heap_frames[NR_BOOT_MODULES][SERVICE_HEAP_PAGES];
static size_t boot_heap_used[NR_BOOT_MODULES];

static int
native_service_map_update(endpoint_t ep, vir_bytes va, phys_bytes pa, int pages,
    int remove)
{
    message m;
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=ep;
    m.SVMCTL_PARAM=remove ? VMCTL_AMD64_UNMAP_BOOT_ANON : VMCTL_AMD64_MAP_BOOT_ANON;
    m.SVMCTL_PTROOT_V=(void *)va;
    m.SVMCTL_PTROOT=pa;
    m.SVMCTL_VALUE=pages;
    return _kernel_call(SYS_VMCTL,&m);
}

static void
service_heap_retire(struct vmproc *vmp, size_t keep)
{
    while (boot_heap_used[vmp->vm_slot]>keep) {
        size_t i=boot_heap_used[vmp->vm_slot]-1;
        phys_bytes pa=boot_heap_frames[vmp->vm_slot][i];
        vir_bytes va=vmp->vm_boot_heap_limit+i*VM_PAGE_SIZE;
        if (!pa || native_service_map_update(vmp->vm_endpoint,va,0,1,1)!=OK)
            panic("VM: boot service heap retirement rejected");
        boot_heap_frames[vmp->vm_slot][i]=0;
        boot_heap_used[vmp->vm_slot]--;
        free_mem(pa/VM_PAGE_SIZE,1);
    }
}

int
vm_native_service_heap_brk(struct vmproc *vmp, vir_bytes addr)
{
    endpoint_t ep;
    phys_bytes root;
    if (!vmp || !MINIX_AMD64_BOOT_ALLOC_SERVICE(vmp->vm_slot) ||
        vmp!=&vmproc[vmp->vm_slot] ||
        native_pt_target(&vmp->vm_pt,&ep,&root)!=OK ||
        ep!=vmp->vm_slot || !vmp->vm_boot_heap_limit ||
        addr<vmp->vm_boot_heap_floor ||
        (addr>vmp->vm_boot_heap_limit &&
            addr-vmp->vm_boot_heap_limit>MINIX_AMD64_BOOT_HEAP_GROWTH))
        return ENOMEM;
    size_t wanted=addr<=vmp->vm_boot_heap_limit ? 0 :
        (addr-vmp->vm_boot_heap_limit-1)/VM_PAGE_SIZE+1;
    const size_t old=boot_heap_used[vmp->vm_slot];
    while (boot_heap_used[vmp->vm_slot]<wanted) {
        phys_bytes pa;
        void *alias=vm_allocpage(&pa,VMP_SPARE);
        if (!alias) {
            service_heap_retire(vmp,old);
            return ENOMEM;
        }
        /* vm_allocpage zeroes the frame through VM's own mapping;
         * remove that writable alias before publishing the service leaf. */
        if (detach_pages((vir_bytes)alias,1)!=pa)
            panic("VM: boot service heap alias retirement");
        vir_bytes va=vmp->vm_boot_heap_limit+boot_heap_used[vmp->vm_slot]*VM_PAGE_SIZE;
        int r=native_service_map_update(ep,va,pa,1,0);
        if (r!=OK) {
            free_mem(pa/VM_PAGE_SIZE,1);
            service_heap_retire(vmp,old);
            return r;
        }
        boot_heap_frames[vmp->vm_slot][boot_heap_used[vmp->vm_slot]++]=pa;
        r=pt_checkrange(&vmp->vm_pt,va,VM_PAGE_SIZE,1);
        if (r!=OK) {
            service_heap_retire(vmp,old);
            return r;
        }
    }
    service_heap_retire(vmp,wanted);
    return OK;
}

static struct pt64_vm_arena *
owned(pt_t *pt)
{
    if (!pt || pt->state!=PT64_VM_INACTIVE) return NULL;
    struct private_pt *slot=private_slot(pt);
    return slot ? &slot->arena : NULL;
}

int
pt_new(pt_t *pt)
{
    if (!pt || pt->state!=PT64_VM_EMPTY) return EBUSY;
    for (size_t i=0;i<VMP_NR;i++) {
        struct private_pt *slot=&roots[i];
        if (slot->arena.pages) continue;
        slot->kernel_root=0;
        slot->kernel_endpoint=NONE;
        slot->fork_root=0;
        phys_bytes base;
        uint64_t *alias=vm_allocpages(&base,VMP_PAGETABLE,TABLE_PAGES);
        if (!alias) return ENOMEM;
        /* The production bitmap admits only frames below 4 GiB. */
        int r=pt64_vm_arena_create(&slot->arena,base,32,alias,TABLE_PAGES,
            slot->used,sizeof(slot->used));
        if (r!=OK) {
            vm_freepages((vir_bytes)alias,TABLE_PAGES);
            return r;
        }
        *pt=slot->arena.pt;
        return OK;
    }
    return ENOMEM;
}

void
pt_free(pt_t *pt)
{
    if (pt && pt->state==PT64_VM_EMPTY) return;
    struct pt64_vm_arena *a=owned(pt);
    if (!a) panic("VM: release of non-private root");
    vir_bytes alias=(vir_bytes)a->words;
    static struct vm_pt64_page scratch[TABLE_PAGES];
    if (vm_pt64_release_empty_tables(&pt->pt_tree,scratch,
        __arraycount(scratch),a->count)!=VM_PT64_OK)
        panic("VM: attempted to release populated or invalid root");
    if (pt64_vm_arena_destroy_empty(a)!=OK)
        panic("VM: attempted to release populated root");
    vm_freepages(alias,TABLE_PAGES);
    memset(pt,0,sizeof(*pt));
}

void
pt_assert(pt_t *pt)
{
    if (owned(pt)) return;
    endpoint_t endpoint;
    phys_bytes expected;
    vmctl_pdbr_t root;
    if (pt && native_pt_target(pt,&endpoint,&expected)==OK &&
        sys_vmctl_get_pdbr(endpoint,&root)==OK && root==expected)
        return;
    panic("VM: unexpected page-table owner");
}

/* A native file leaf must still describe the authenticated ordinary file
 * region. This is a VM-side consistency check, not a kernel map receipt. */
static int native_file_leaf_metadata(const struct vmproc *vmp,
    const struct vir_region *vr, vir_bytes va)
{
    if (!vr || vr->parent!=vmp || vr->def_memtype!=&mem_type_mappedfile ||
        !vr->param.file.inited) return EFAULT;
    const struct fdref *file=vr->param.file.fdref;
    if (!file || file->fd<0 || file->refcount<=0 ||
        !file->close_request || file->dev==NO_DEV || file->ino==VMC_NO_INODE ||
        vr->param.file.clearend || (vr->flags!=0 && vr->flags!=VR_WRITABLE) ||
        (vr->param.file.shared && (vr->flags&VR_WRITABLE)) ||
        va<vr->vaddr || va-vr->vaddr>=vr->length ||
        (va-vr->vaddr)%VM_PAGE_SIZE || vr->param.file.offset%VM_PAGE_SIZE ||
        vr->param.file.offset>INT64_MAX ||
        va-vr->vaddr>(u64_t)INT64_MAX-vr->param.file.offset)
        return EFAULT;
    return OK;
}

/* A new alias must originate from the exact current file-cache entry.
 * Existing aliases may outlive that entry, so this check is used only
 * after the kernel has reported that the leaf is absent. */
static int native_file_cache_source(const struct vir_region *vr,
    const struct phys_region *pr)
{
    const struct fdref *file=vr->param.file.fdref;
    const struct phys_block *pb=pr->ph;
    if ((pb->flags&(PBF_INCACHE|PBF_NATIVE_CACHE))!=
        (PBF_INCACHE|PBF_NATIVE_CACHE)) return ENOTSUP;
    const struct cached_page *cp=find_cached_page_byino(file->dev,
        file->ino,vr->param.file.offset+pr->offset,0);
    if (!cp || cp->page!=pb || (cp->flags&VMSF_ONCE)) return ENOTSUP;
    return OK;
}

/* Before detaching ordinary file leaves, prove every resident borrowed
 * leaf against the existing kernel verifier. Holes own no live page.
 * The kernel performs the atomic page-table retirement afterwards; VM
 * does not release a cache or region reference while any preflight fails. */
static int native_file_unmap_preflight(struct vmproc *vmp,
    endpoint_t endpoint, vir_bytes va, size_t bytes)
{
    for (size_t off=0;off<bytes;off+=VM_PAGE_SIZE) {
        vir_bytes addr=va+off;
        struct phys_region *pr=NULL;
        struct vir_region *vr=map_lookup(vmp,addr,&pr);
        if (!vr || vr->def_memtype!=&mem_type_mappedfile) continue;
        int r=native_file_leaf_metadata(vmp,vr,addr);
        if (r!=OK) return r;
        if (pr && (!pr->ph || pr->parent!=vr || pr->offset!=addr-vr->vaddr))
            return EFAULT;
        if (!pr || pr->ph->phys==MAP_NONE) {
            if (pt_checkrange(&vmp->vm_pt,addr,VM_PAGE_SIZE,0)!=EFAULT)
                return EFAULT;
            continue;
        }
        if (pr->memtype==&mem_type_anon) {
            /* Private COW is not a cache release. Preserve the existing
             * exclusive-owner and kernel private-page retirement path. */
            if (vr->param.file.shared || !(vr->flags&VR_WRITABLE) ||
                pr->ph->flags || !pb_exclusive_mapping(pr)) return EFAULT;
            continue;
        }
        if (pr->memtype!=&mem_type_mappedfile) return EFAULT;
        message verify;
        memset(&verify,0,sizeof(verify));
        verify.SVMCTL_WHO=endpoint;
        verify.SVMCTL_PARAM=VMCTL_AMD64_VERIFY_USER_CACHE;
        verify.SVMCTL_PTROOT_V=(void *)addr;
        verify.SVMCTL_PTROOT=pr->ph->phys;
        verify.SVMCTL_VALUE=1;
        r=_kernel_call(SYS_VMCTL,&verify);
        if (r!=OK) return r;
    }
    return OK;
}

int
pt_writemap(struct vmproc *vmp, pt_t *pt, vir_bytes va, phys_bytes pa,
    size_t bytes, u32_t flags, u32_t wmf)
{
    /* Serialized VM main loop. Reserve rollback space outside its stack. */
    static struct vm_pt64_undo undo[WRITE_PAGES*VM_PT64_UNDO_PER_PAGE];
    static struct vm_pt64_page allocated[WRITE_PAGES*VM_PT64_ALLOC_PER_PAGE];
    const struct vm_pt64_workspace workspace={
        undo,__arraycount(undo),allocated,__arraycount(allocated)
    };
    if (pt && pt->state==PT64_VM_SEALED) {
        /* Active kernel-owned roots are updated only through their
         * independently admitted private anonymous arenas. */
        endpoint_t ep;
        phys_bytes root;
        if (!vmp || vmp->vm_slot<0 || vmp->vm_slot>=NR_PROCS ||
            vmp!=&vmproc[vmp->vm_slot] || &vmp->vm_pt!=pt ||
            native_pt_target(pt,&ep,&root)!=OK || ep!=vmp->vm_endpoint ||
            !bytes || (bytes%VM_PAGE_SIZE) || bytes/VM_PAGE_SIZE>1024 ||
            (va%VM_PAGE_SIZE) || (wmf&~WMF_OVERWRITE)) return EINVAL;
        int user=vm_native_user_anon_owner(vmp);
        if (!user && (!MINIX_AMD64_BOOT_ALLOC_SERVICE(vmp->vm_slot) ||
            ep!=vmp->vm_slot)) return EINVAL;
        vir_bytes base=user ? MINIX_AMD64_USER_ANON_BASE : MINIX_AMD64_BOOT_ANON_BASE;
        vir_bytes limit=user ? MINIX_AMD64_USER_ANON_END : MINIX_AMD64_BOOT_ANON_END;
        if (va<base || va>=limit || bytes>limit-va) return EINVAL;
        message m;
        memset(&m,0,sizeof(m));
        m.SVMCTL_WHO=ep;
        m.SVMCTL_PTROOT_V=(void *)va;
        m.SVMCTL_VALUE=bytes/VM_PAGE_SIZE;
        if (pa==MAP_NONE && !flags) {
            if (user && vmp->vm_slot>=NR_BOOT_MODULES) {
                int r=native_file_unmap_preflight(vmp,ep,va,bytes);
                if (r!=OK) return r;
            }
            m.SVMCTL_PARAM=user ? VMCTL_AMD64_UNMAP_USER_ANON : VMCTL_AMD64_UNMAP_BOOT_ANON;
        } else if (pa!=MAP_NONE && flags==(PTF_PRESENT|PTF_USER|PTF_WRITE)) {
            m.SVMCTL_PARAM=user ? VMCTL_AMD64_MAP_USER_ANON : VMCTL_AMD64_MAP_BOOT_ANON;
            if (user && vmp->vm_slot>=NR_BOOT_MODULES &&
                bytes==VM_PAGE_SIZE) {
                struct phys_region *pr=NULL;
                struct vir_region *vr=map_lookup(vmp,va,&pr);
                /* mem_cow stages its private candidate without changing
                 * the original mapped-file reference. A present leaf
                 * requires the separate exact write-fault transaction;
                 * an absent leaf must not publish the COW candidate. */
                if (vr && pr && vr->parent==vmp && pr->parent==vr &&
                    pr->offset==va-vr->vaddr &&
                    vr->flags==VR_WRITABLE &&
                    vr->def_memtype==&mem_type_mappedfile &&
                    vr->param.file.inited && vr->param.file.fdref &&
                    pr->memtype==&mem_type_mappedfile && pr->ph &&
                    pr->ph->phys!=MAP_NONE && pr->ph->phys!=pa) {
                    int metadata=native_file_leaf_metadata(vmp,vr,va);
                    if (metadata!=OK || vr->param.file.shared) return EFAULT;
                    phys_bytes predecessor=pr->ph->phys;
                    if (!predecessor || predecessor>=MINIX_AMD64_BOOT_ALLOC_LIMIT ||
                        predecessor%VM_PAGE_SIZE) return EFAULT;
                    message verify=m;
                    verify.SVMCTL_PTROOT=predecessor;
                    verify.SVMCTL_PARAM=VMCTL_AMD64_VERIFY_USER_CACHE;
                    int r=_kernel_call(SYS_VMCTL,&verify);
                    if (r==OK) {
                        m.SVMCTL_PARAM=VMCTL_AMD64_COW_USER_CACHE;
                        m.SVMCTL_VALUE=predecessor/VM_PAGE_SIZE;
                    } else return r;
                }
            }
            /* Cache recycling has a distinct kernel operation. Only an
             * actual single-page MFS cache region referencing its pinned
             * block may request the remap; ordinary anon cannot use it. */
            if (vmp==&vmproc[MFS_PROC_NR] && bytes==VM_PAGE_SIZE) {
                struct phys_region *pr=NULL;
                struct vir_region *vr=map_lookup(vmp,va,&pr);
                if (vr && pr && vr->parent==vmp && pr->parent==vr &&
                    pr->offset==va-vr->vaddr &&
                    vr->def_memtype==&mem_type_cache && pr->memtype==&mem_type_cache &&
                    pr->ph && pr->ph->phys==pa && (pr->ph->flags&PBF_NATIVE_CACHE)) {
                    /* The cache lookup admitted only ordinary cache-only
                     * reuse or exact reader-backed canonical reattachment.
                     * Kernel verifies the independent role state. */
                    m.SVMCTL_PARAM=pr->ph->refcount>2 ?
                        VMCTL_AMD64_REATTACH_MFS_CACHE : VMCTL_AMD64_MAP_MFS_CACHE;
                }
            }
            m.SVMCTL_PTROOT=pa;
        } else if (user && vmp->vm_slot>=NR_BOOT_MODULES &&
            pa!=MAP_NONE && bytes==VM_PAGE_SIZE &&
            flags==(PTF_PRESENT|PTF_USER|PTF_READ)) {
            /* Only an already authenticated ordinary file region can
             * refer to a pinned root-MFS frame. Do not treat arbitrary
             * read-only physical memory as a cache-backed leaf. */
            struct phys_region *pr=NULL;
            struct vir_region *vr=map_lookup(vmp,va,&pr);
            if (!vr || !pr || !pr->ph || vr->parent!=vmp || pr->parent!=vr ||
                pr->offset!=va-vr->vaddr || vr->def_memtype!=&mem_type_mappedfile ||
                pr->memtype!=&mem_type_mappedfile ||
                !vr->param.file.inited || !vr->param.file.fdref ||
                vr->param.file.clearend || pr->ph->phys!=pa) return ENOTSUP;
            int metadata=native_file_leaf_metadata(vmp,vr,va);
            if (metadata!=OK) return metadata;
            /* Reading an already-published leaf must not establish a
             * second reference or require another fault receipt. Prove
             * its physical identity and exact RO/NX protection in the
             * live kernel root. Only a genuinely absent leaf may map. */
            m.SVMCTL_PTROOT=pa;
            message verify=m;
            verify.SVMCTL_PARAM=VMCTL_AMD64_VERIFY_USER_CACHE;
            int r=_kernel_call(SYS_VMCTL,&verify);
            if (r!=ENOENT) return r;
            r=native_file_cache_source(vr,pr);
            if (r!=OK) return r;
            m.SVMCTL_PARAM=VMCTL_AMD64_MAP_USER_CACHE;
        } else return ENOTSUP;
        return _kernel_call(SYS_VMCTL,&m);
    }
    if ((vmp && &vmp->vm_pt!=pt) || !owned(pt)) return EBUSY;
    if (!bytes || !va || va>=kernel_boot_info.user_end ||
        bytes>kernel_boot_info.user_end-va ||
        (flags && (!(flags&PTF_USER) || (flags&PTF_GLOBAL)))) return EINVAL;
    if (flags && !(wmf&WMF_WRITEFLAGSONLY)) {
        if (!pa || pa>=MINIX_AMD64_BOOT_ALLOC_LIMIT ||
            bytes>MINIX_AMD64_BOOT_ALLOC_LIMIT-pa) return EINVAL;
        for (size_t i=0;i<VMP_NR;i++) {
            struct pt64_vm_arena *a=&roots[i].arena;
            if (a->pages && pa<a->end && pa+bytes>a->base) return EINVAL;
        }
    }
    return pt64_vm_write(pt,va,pa,bytes,flags,wmf,&workspace);
}

#include "pt64_vm_boot_image.h"

/* One writable VM staging alias per payload. Detach it without returning
 * the frame to the bitmap before installing any target leaf. */
static int
service_alloc(void *arg, phys_bytes *pa, unsigned char **alias)
{
    (void)arg;
    *alias=vm_allocpage(pa,VMP_SPARE);
    return *alias ? OK : ENOMEM;
}

static int
service_detach(void *arg, phys_bytes pa, unsigned char *alias)
{
    (void)arg;
    return detach_pages((vir_bytes)alias,1)==pa ? OK : EFAULT;
}

static void
service_free(void *arg, phys_bytes pa)
{
    (void)arg;
    free_mem(pa/VM_PAGE_SIZE,1);
}

static int
service_read(void *arg, phys_bytes pa, unsigned char *dst, size_t n)
{
    (void)arg;
    return sys_physcopy(NONE,pa,SELF,(vir_bytes)dst,n,0);
}

int
pt_prepare_service(struct vmproc *vmp, struct pt64_vm_boot_page *pages,
    size_t count, struct pt64_vm_boot_service *result)
{
    static const struct pt64_vm_boot_module_ops ops={
        service_alloc,service_detach,service_free,service_read
    };
    static _Alignas(16) char header[VM_PAGE_SIZE],stack[VM_PAGE_SIZE];
    static struct libexec_native_image_plan plan;
    struct pt64_vm_boot_heap heap;
    if (!vmp || !owned(&vmp->vm_pt) || !vmp->vm_boot ||
        vmp->vm_boot->proc_nr!=vmp->vm_slot ||
        vmp->vm_boot->endpoint!=vmp->vm_endpoint ||
        vmp->vm_slot==VM_PROC_NR || !(vmp->vm_flags&VMF_INUSE))
        return EINVAL;
    /* A real pre-mapped bootstrap reserve, not a general active-root
     * allocator. Reserve a bounded 256 KiB after the ELF data segment
     * for the small initial system-service allocations. */
    const vir_bytes stack_bytes=vmp->vm_slot==INIT_PROC_NR ?
        PT64_NATIVE_INIT_STACK_BYTES : 64*1024;
    int r=pt64_vm_load_boot_module_heap(&vmp->vm_pt,vmp->vm_boot,
        kernel_boot_info.user_sp,stack_bytes,&ops,NULL,header,sizeof(header),
        &plan,pages,count,stack,sizeof(stack),result,PT64_SERVICE_HEAP_PAGES*VM_PAGE_SIZE,&heap);
    if (r==OK) {
        vmp->vm_boot_heap_floor=heap.floor;
        vmp->vm_boot_heap_brk=heap.floor;
        vmp->vm_boot_heap_limit=heap.limit;
    }
    return r;
}

/* One synchronous, VM-internal bootstrap request at a time. No pointer
 * or table alias survives the call. Normal dynamic-root admission needs
 * separate kernel ownership, refcounting and quiescence. */
static const struct pt64_boot_bind *pending_boot;
static pt_t *pending_pt;
static endpoint_t pending_endpoint;

int
pt_bind(pt_t *pt, struct vmproc *who)
{
    if (!who || !pt || pt!=&who->vm_pt || who->vm_slot<0 ||
        who->vm_slot>=VMP_NR || who!=&vmproc[who->vm_slot] ||
        !(who->vm_flags&VMF_INUSE)) return EINVAL;
    vmctl_pdbr_t root=0;
    if (pt->state==PT64_VM_KERNEL_OWNED) {
        if (who!=&vmproc[VM_PROC_NR] || who->vm_endpoint!=VM_PROC_NR)
            return EINVAL;
        int r=sys_vmctl_get_pdbr(SELF,&root);
        if (r!=OK) return r;
        return root && root==pt->pt_tree.root.phys ? OK : EBUSY;
    }
    struct private_pt *slot=private_slot(pt);
    if (!slot) return EBUSY;
    if (pt->state==PT64_VM_SEALED) {
        if (!slot->kernel_root || slot->kernel_endpoint!=who->vm_endpoint)
            return EBUSY;
        int r=sys_vmctl_get_pdbr(who->vm_endpoint,&root);
        if (r!=OK) return r;
        return root==slot->kernel_root ? OK : EBUSY;
    }
    if (pt->state!=PT64_VM_INACTIVE || slot->kernel_root ||
        pt!=pending_pt || !pending_boot || pending_endpoint!=who->vm_endpoint ||
        !who->vm_boot || who->vm_boot->endpoint!=who->vm_endpoint ||
        who->vm_boot->proc_nr!=who->vm_slot)
        return ENOTSUP;
    message m;
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=who->vm_endpoint;
    m.SVMCTL_PARAM=VMCTL_AMD64_BIND_BOOT;
    m.SVMCTL_PTROOT_V=(void *)pending_boot;
    m.SVMCTL_VALUE=sizeof(*pending_boot);
    int r=_kernel_call(SYS_VMCTL,&m);
    if (r!=OK) return r;
    /* The kernel committed a separate root. Its identity is not the
     * VM-private construction arena. Record the exact endpoint and
     * returned physical identity before any later revalidation. */
    if (sys_vmctl_get_pdbr(who->vm_endpoint,&root)!=OK || !root ||
        root==pt->pt_tree.root.phys || (root&(VM_PAGE_SIZE-1)) ||
        root>=MINIX_AMD64_BOOT_ALLOC_LIMIT || pt64_vm_seal(pt)!=OK)
        panic("VM: cannot record admitted boot root");
    slot->kernel_root=root;
    slot->kernel_endpoint=who->vm_endpoint;
    return OK;
}

/* The kernel builds a separate root from a snapshot. Retain the sealed
 * private tree and all payload frames for the lifetime of that root. */
int
pt_bind_boot(struct vmproc *vmp, const struct pt64_vm_boot_page *pages,
    const struct pt64_vm_boot_service *service)
{
    static struct pt64_boot_bind req;
    static struct vm_pt64_page seen[TABLE_PAGES];
    static struct vm_pt64_user_page snapshot[PT64_SERVICE_BIND_PAGES];
    size_t leaves;
    struct pt64_vm_arena *a;
    if (pending_boot) return EBUSY;
    if (!vmp || !(a=owned(&vmp->vm_pt)) || !vmp->vm_boot ||
        vmp->vm_boot->endpoint!=vmp->vm_endpoint ||
        vmp->vm_boot->proc_nr!=vmp->vm_slot || !pages || !service ||
        !service->image.page_count || service->image.page_count>PT64_SERVICE_BIND_PAGES)
        return EINVAL;
    if (vm_pt64_snapshot_user(&vmp->vm_pt.pt_tree,seen,__arraycount(seen),
        a->count,snapshot,__arraycount(snapshot),&leaves)!=VM_PT64_OK ||
        leaves!=service->image.page_count) return EINVAL;
    memset(&req,0,sizeof(req));
    req.service=*service;
    if (MINIX_AMD64_BOOT_ALLOC_SERVICE(vmp->vm_slot))
        req.service_heap_limit=vmp->vm_boot_heap_limit;
    for (size_t i=0;i<service->image.page_count;i++) {
        struct vm_pt64_mapping leaf;
        for (size_t j=0;j<i;++j)
            if (pages[j].va==pages[i].va) return EINVAL;
        if (vm_pt64_lookup(&vmp->vm_pt.pt_tree,pages[i].va,&leaf)!=VM_PT64_OK ||
            leaf.phys!=pages[i].phys || leaf.prot!=pages[i].prot) return EINVAL;
        req.pages[i]=(struct pt64_vm_boot_page){
            snapshot[i].va,snapshot[i].phys,snapshot[i].prot};
    }
    pending_boot=&req;
    pending_pt=&vmp->vm_pt;
    pending_endpoint=vmp->vm_endpoint;
    int r=pt_bind(&vmp->vm_pt,vmp);
    pending_boot=NULL;
    pending_pt=NULL;
    pending_endpoint=NONE;
    return r;
}

/* The ordinary VM service owns the region inventory. Keep the low-level
 * boot binding reusable by the independent firmware fixture, which does
 * not construct a production VM region allocator. */
static struct vm_pt64_page boot_region_seen[TABLE_PAGES];
static struct vm_pt64_user_page boot_region_snapshot[PT64_BOOT_BIND_PAGES];

/* Only the static RS construction image and its exact sealed binding
 * may use the RS inventory. This confers no ordinary user privileges. */
int
vm_native_rs_image(struct vmproc *vmp)
{
    if (vmp!=&vmproc[RS_PROC_NR] || vmp->vm_slot!=RS_PROC_NR ||
        vmp->vm_endpoint!=RS_PROC_NR || !vmp->vm_boot ||
        vmp->vm_boot->proc_nr!=RS_PROC_NR || vmp->vm_boot->endpoint!=RS_PROC_NR ||
        !(vmp->vm_flags&VMF_INUSE) || (vmp->vm_flags&VMF_EXITING)) return 0;
    if (vmp->vm_pt.state==PT64_VM_INACTIVE) return owned(&vmp->vm_pt)!=NULL;
    return vmp->vm_pt.state==PT64_VM_SEALED && pt_bind(&vmp->vm_pt,vmp)==OK;
}

static int
pt_boot_region_snapshot(struct vmproc *vmp, size_t *count)
{
    if (!vmp) return EINVAL;
    struct private_pt *slot=private_slot(&vmp->vm_pt);
    if (vmp!=&vmproc[INIT_PROC_NR] && !vm_native_rs_image(vmp) &&
        !vm_native_exec_anon_owner(vmp)) {
        if (!slot || !slot->fork_root || vmp->vm_slot<NR_BOOT_MODULES ||
            vmp->vm_slot>=NR_PROCS || vmp!=&vmproc[vmp->vm_slot] || vmp->vm_boot ||
            !(vmp->vm_flags&VMF_INUSE) || (vmp->vm_flags&VMF_EXITING) ||
            vmp->vm_pt.state!=PT64_VM_SEALED || pt_bind(&vmp->vm_pt,vmp)!=OK)
            return EINVAL;
    }
    if (!slot || vm_pt64_snapshot_user(&vmp->vm_pt.pt_tree,boot_region_seen,
        __arraycount(boot_region_seen),slot->arena.count,boot_region_snapshot,
        __arraycount(boot_region_snapshot),count)!=VM_PT64_OK) return EFAULT;
    return OK;
}

int
pt_record_boot_regions(struct vmproc *vmp)
{
    size_t count;
    int r=pt_boot_region_snapshot(vmp,&count);
    if (r!=OK) return r;
    return map_boot_regions_add(vmp,boot_region_snapshot,count);
}

int
pt_verify_boot_regions(struct vmproc *vmp)
{
    size_t count;
    int r=pt_boot_region_snapshot(vmp,&count);
    if (r!=OK) return r;
    return map_boot_regions_check(vmp,boot_region_snapshot,count);
}

/* Boot-service brk extensions are owned separately from the pinned
 * construction leaves and the region allocator. Merge them in VA order
 * without changing any live mapping or accepting a duplicate frame. */
static int
rs_heap_inventory(struct vmproc *vmp, struct vm_pt64_user_page *pages,
    size_t *count, size_t capacity)
{
    const vir_bytes limit=vmp->vm_boot_heap_limit, brk=vmp->vm_boot_heap_brk;
    const size_t used=boot_heap_used[RS_PROC_NR];
    if (!limit || limit%VM_PAGE_SIZE || !vmp->vm_boot_heap_floor ||
        limit<vmp->vm_boot_heap_floor || brk<vmp->vm_boot_heap_floor ||
        used>SERVICE_HEAP_PAGES || used!=(brk<=limit ? 0 :
            (brk-limit-1)/VM_PAGE_SIZE+1)) return EFAULT;
    if (*count>capacity || used>capacity-*count) return E2BIG;
    if (!used) return OK;
    if (limit>=kernel_boot_info.user_end ||
        used>(kernel_boot_info.user_end-limit)/VM_PAGE_SIZE) return EFAULT;
    size_t pos=0;
    while (pos<*count && pages[pos].va<limit) ++pos;
    if (pos<*count && pages[pos].va<limit+used*VM_PAGE_SIZE) return EFAULT;
    for (size_t i=0;i<used;i++) {
        phys_bytes pa=boot_heap_frames[RS_PROC_NR][i];
        if (!pa || pa%VM_PAGE_SIZE || pa>=MINIX_AMD64_BOOT_ALLOC_LIMIT ||
            pt_checkrange(&vmp->vm_pt,limit+i*VM_PAGE_SIZE,VM_PAGE_SIZE,1)!=OK)
            return EFAULT;
        for (size_t j=0;j<*count;j++)
            if (pages[j].phys==pa) return EFAULT;
        for (size_t j=0;j<i;j++)
            if (boot_heap_frames[RS_PROC_NR][j]==pa) return EFAULT;
    }
    memmove(pages+pos+used,pages+pos,(*count-pos)*sizeof(*pages));
    for (size_t i=0;i<used;i++)
        pages[pos+i]=(struct vm_pt64_user_page){limit+i*VM_PAGE_SIZE,
            boot_heap_frames[RS_PROC_NR][i],VM_PT64_USER|VM_PT64_WRITE};
    *count+=used;
    return OK;
}

int
pt_verify_rs_memory(struct vmproc *vmp)
{
    size_t count;
    if (!vm_native_rs_image(vmp) || vmp->vm_pt.state!=PT64_VM_SEALED)
        return EINVAL;
    int r=pt_boot_region_snapshot(vmp,&count);
    if (r!=OK) return r;
    r=map_exec_fork_inventory(vmp,boot_region_snapshot,&count,
        __arraycount(boot_region_snapshot));
    if (r!=OK) return r;
    return rs_heap_inventory(vmp,boot_region_snapshot,&count,
        __arraycount(boot_region_snapshot));
}

/* Release only the detached child payload and its own private tables.
 * Do not release or remap a parent's leaf, even when clone preparation
 * fails partway through. The caller retains the record until admission. */
void
pt_discard_boot_clone(pt_t *child, struct pt64_vm_boot_page *pages, size_t count)
{
    if (!child || !owned(child) || !pages || count>PT64_BOOT_BIND_PAGES)
        panic("VM: invalid detached clone discard");
    /* Validate the complete detached inventory before releasing any
     * payload frame. The construction root is inactive and serialized. */
    for (size_t i=0;i<count;++i) {
        const struct pt64_vm_boot_page *p=&pages[i];
        struct vm_pt64_mapping leaf;
        if (vm_pt64_lookup(&child->pt_tree,p->va,&leaf)!=VM_PT64_OK ||
            leaf.phys!=p->phys || leaf.prot!=p->prot)
            panic("VM: detached clone ownership invariant");
        for (size_t j=0;j<i;++j)
            if (pages[j].va==p->va || pages[j].phys==p->phys)
                panic("VM: detached clone duplicate ownership");
    }
    while (count) {
        struct pt64_vm_boot_page *p=&pages[--count];
        struct vm_pt64_mapping leaf;
        if (vm_pt64_lookup(&child->pt_tree,p->va,&leaf)!=VM_PT64_OK ||
            leaf.phys!=p->phys || leaf.prot!=p->prot ||
            pt_writemap(NULL,child,p->va,MAP_NONE,VM_PAGE_SIZE,0,WMF_OVERWRITE)!=OK)
            panic("VM: detached clone ownership invariant");
        free_mem(p->phys/VM_PAGE_SIZE,1);
        memset(p,0,sizeof(*p));
    }
    pt_free(child);
}

/* Verify file references against the original admitted live root, before
 * any fork/exec retirement starts. This never publishes a cache leaf.
 * The detached image path still needs its own durable release proof. */
int pt_verify_native_borrowed_inventory(struct vmproc *vmp)
{
    static struct vm_native_borrowed_file_ref refs[PT64_BOOT_BIND_PAGES];
    if (!vmp || vmp->vm_slot<NR_BOOT_MODULES || vmp->vm_slot>=NR_PROCS ||
        vmp!=&vmproc[vmp->vm_slot] || vmp->vm_boot ||
        !(vmp->vm_flags&VMF_INUSE) || (vmp->vm_flags&VMF_EXITING))
        return EINVAL;
    size_t count;
    int r=map_native_borrowed_file_inventory(vmp,refs,&count,
        __arraycount(refs));
    if (r!=OK || !count) return r;
    endpoint_t endpoint;
    phys_bytes root;
    vmctl_pdbr_t admitted_root=0;
    if (native_pt_target(&vmp->vm_pt,&endpoint,&root)!=OK ||
        endpoint!=vmp->vm_endpoint ||
        sys_vmctl_get_pdbr(endpoint,&admitted_root)!=OK ||
        root!=admitted_root) {
        r=EFAULT;
        goto done;
    }
    for (size_t i=0;i<count;++i) {
        const struct vm_native_borrowed_file_ref *ref=&refs[i];
        if (ref->kind==VM_NATIVE_BORROWED_HOLE) {
            if (ref->block || pt_checkrange(&vmp->vm_pt,ref->va,
                VM_PAGE_SIZE,0)!=EFAULT) {
                r=EFAULT;
                goto done;
            }
            continue;
        }
        if (ref->kind!=VM_NATIVE_BORROWED_RESIDENT || !ref->block) {
            r=EFAULT;
            goto done;
        }
        message verify;
        memset(&verify,0,sizeof(verify));
        verify.SVMCTL_WHO=endpoint;
        verify.SVMCTL_PARAM=VMCTL_AMD64_VERIFY_USER_CACHE;
        verify.SVMCTL_PTROOT_V=(void *)ref->va;
        verify.SVMCTL_PTROOT=ref->block->phys;
        verify.SVMCTL_VALUE=1;
        r=_kernel_call(SYS_VMCTL,&verify);
        if (r!=OK) goto done;
    }
done:
    /* Clear the full fixed-size scratch object. Keep the known object
     * extent visible to FORTIFY and remove every borrowed pointer. */
    memset(refs,0,sizeof(refs));
    return r;
}

/* Verify only the file part here: the existing exclusive inventory and
 * kernel exec transaction verify the owned predecessor separately. The
 * private COW range check is an access check, not a physical receipt. */
static int pt_verify_native_predecessor_files(struct vmproc *vmp,
    const struct vm_native_predecessor_page *pages,size_t count)
{
    size_t i;
    for (i=0;i<count;++i)
        if (pages[i].kind!=VM_NATIVE_PREDECESSOR_PINNED &&
            pages[i].kind!=VM_NATIVE_PREDECESSOR_ANON) break;
    if (i==count) return OK;
    endpoint_t endpoint;
    phys_bytes root;
    vmctl_pdbr_t admitted_root=0;
    if (native_pt_target(&vmp->vm_pt,&endpoint,&root)!=OK ||
        endpoint!=vmp->vm_endpoint ||
        sys_vmctl_get_pdbr(endpoint,&admitted_root)!=OK ||
        root!=admitted_root) return EFAULT;
    for (;i<count;++i) {
        const struct vm_native_predecessor_page *p=&pages[i];
        if (p->kind==VM_NATIVE_PREDECESSOR_FILE_HOLE) {
            if (pt_checkrange(&vmp->vm_pt,p->va,VM_PAGE_SIZE,0)!=EFAULT)
                return EFAULT;
        } else if (p->kind==VM_NATIVE_PREDECESSOR_PRIVATE_COW) {
            if (pt_checkrange(&vmp->vm_pt,p->va,VM_PAGE_SIZE,1)!=OK)
                return EFAULT;
        } else if (p->kind==VM_NATIVE_PREDECESSOR_BORROWED) {
            message verify;
            memset(&verify,0,sizeof(verify));
            verify.SVMCTL_WHO=endpoint;
            verify.SVMCTL_PARAM=VMCTL_AMD64_VERIFY_USER_CACHE;
            verify.SVMCTL_PTROOT_V=(void *)p->va;
            verify.SVMCTL_PTROOT=p->phys;
            verify.SVMCTL_VALUE=1;
            int r=_kernel_call(SYS_VMCTL,&verify);
            if (r!=OK) return r;
        }
    }
    return OK;
}

/* The existing transaction still consumes only exactly the old exclusive
 * inventory. Do not silently drop borrowed, COW or hole records from a
 * typed inventory in order to call the exclusive kernel transaction. */
static int pt_native_predecessor_matches_exclusive(
    const struct vm_native_predecessor_page *pages,size_t count,
    const struct vm_pt64_user_page *owned,size_t owned_count)
{
    if (count!=owned_count) return EFAULT;
    for (size_t i=0;i<count;++i) {
        const struct vm_native_predecessor_page *p=&pages[i];
        if ((p->kind!=VM_NATIVE_PREDECESSOR_PINNED &&
            p->kind!=VM_NATIVE_PREDECESSOR_ANON) ||
            p->va!=owned[i].va || p->phys!=owned[i].phys ||
            p->prot!=owned[i].prot) return EFAULT;
    }
    return OK;
}

/* Project the already validated VM predecessor into the existing kernel
 * exec manifest. Only resident leaves appear in that manifest, with the
 * exact role that the kernel independently derives from the live root.
 * Lazy file regions remain in the VM retirement journal. */
static int native_predecessor_exec_projection(
    const struct vm_native_predecessor_page *pages,size_t count,
    struct pt64_vm_boot_page *resident,unsigned char *roles,size_t capacity,
    size_t *written)
{
    if (!pages || !count || !resident || !roles || !written ||
        count>PT64_BOOT_BIND_PAGES || capacity>PT64_BOOT_BIND_PAGES)
        return EINVAL;
    size_t n=0;
    for (size_t i=0;i<count;++i) {
        const struct vm_native_predecessor_page *p=&pages[i];
        unsigned char role;
        switch (p->kind) {
        case VM_NATIVE_PREDECESSOR_FILE_HOLE:
            continue;
        case VM_NATIVE_PREDECESSOR_BORROWED:
            role=PT64_EXEC_PREVIOUS_BORROWED;
            break;
        case VM_NATIVE_PREDECESSOR_PINNED:
        case VM_NATIVE_PREDECESSOR_ANON:
        case VM_NATIVE_PREDECESSOR_PRIVATE_COW:
            role=PT64_EXEC_PREVIOUS_OWNED;
            break;
        default:
            return EFAULT;
        }
        if (n>=capacity) return E2BIG;
        resident[n]=(struct pt64_vm_boot_page){p->va,p->phys,p->prot};
        roles[n++]=role;
    }
    if (!n) return EFAULT;
    *written=n;
    return OK;
}

/* A fork duplicates owned resident data, while clean file pages keep their
 * backing descriptor and start as absent child leaves. The kernel checks
 * the complete parent root and independently identifies the same omissions. */
static int native_predecessor_fork_projection(
    const struct vm_native_predecessor_page *pages,size_t count,
    struct vm_pt64_user_page *owned,size_t capacity,size_t *written)
{
    size_t n=0;
    if (!pages || !count || !owned || !written || count>PT64_BOOT_BIND_PAGES ||
        capacity>PT64_BOOT_BIND_PAGES) return EINVAL;
    for (size_t i=0;i<count;++i) {
        const struct vm_native_predecessor_page *p=&pages[i];
        if (p->kind==VM_NATIVE_PREDECESSOR_BORROWED ||
            p->kind==VM_NATIVE_PREDECESSOR_FILE_HOLE) continue;
        if (p->kind!=VM_NATIVE_PREDECESSOR_PINNED &&
            p->kind!=VM_NATIVE_PREDECESSOR_ANON &&
            p->kind!=VM_NATIVE_PREDECESSOR_PRIVATE_COW) return EFAULT;
        if (n>=capacity) return E2BIG;
        owned[n++]=(struct vm_pt64_user_page){p->va,p->phys,p->prot};
    }
    if (!n) return EFAULT;
    *written=n;
    return OK;
}

/* Eager copy of the real quiescent parent into an unpublished, independently
 * owned tree. VM allocates each payload frame, copies the actual live page
 * using the existing request-scoped virtual-copy path and retires its RW/NX
 * alias before the final child leaf is installed. No kernel slot is created
 * or made runnable here. Keep this separate from dynamic-root admission. */
int
pt_clone_boot_root(struct vmproc *parent, pt_t *child,
    struct pt64_vm_boot_page *pages, size_t capacity, size_t *count)
{
    if (!parent ||
        parent->vm_pt.state!=PT64_VM_SEALED || !child ||
        child->state!=PT64_VM_EMPTY || !pages || !count) return EINVAL;
    size_t nr;
    int r=pt_boot_region_snapshot(parent,&nr);
    if (r!=OK) return r;
    if (!nr || nr>capacity || nr>PT64_BOOT_BIND_PAGES) return E2BIG;
    /* INIT and RS retain their established exclusive path. For an ordinary
     * dynamic user, validate all file references before selecting only
     * the leaves that the child actually has to copy. */
    static struct vm_native_predecessor_page source_records[PT64_BOOT_BIND_PAGES];
    size_t source_count=0;
    int files=0;
    if (parent->vm_slot>=NR_BOOT_MODULES && !parent->vm_boot) {
        r=map_native_predecessor_inventory(parent,boot_region_snapshot,nr,
            source_records,&source_count,__arraycount(source_records));
        if (r!=OK) return r;
        r=pt_verify_native_predecessor_files(parent,source_records,source_count);
        if (r!=OK) return r;
        for (size_t i=0;i<source_count;++i)
            if (source_records[i].kind!=VM_NATIVE_PREDECESSOR_PINNED &&
                source_records[i].kind!=VM_NATIVE_PREDECESSOR_ANON) files=1;
    }
    if (files)
        r=native_predecessor_fork_projection(source_records,source_count,
            boot_region_snapshot,capacity,&nr);
    else
        r=map_exec_fork_inventory(parent,boot_region_snapshot,&nr,capacity);
    if (r!=OK) return r;
    if (parent==&vmproc[RS_PROC_NR]) {
        r=rs_heap_inventory(parent,boot_region_snapshot,&nr,capacity);
        if (r!=OK) return r;
    }
    r=pt_new(child);
    if (r!=OK) return r;
    size_t done=0;
    for (size_t i=0;i<nr;++i) {
        const struct vm_pt64_user_page source=boot_region_snapshot[i];
        phys_bytes pa;
        void *alias=vm_allocpage(&pa,VMP_SPARE);
        if (!alias) { r=ENOMEM; goto failed; }
        /* The bitmap must never hand out any live parent or earlier
         * detached child frame, not just the current source leaf. */
        for (size_t j=0;j<nr;++j)
            if (pa==boot_region_snapshot[j].phys)
                panic("VM: clone received parent frame");
        if (files) for (size_t j=0;j<source_count;++j)
            if (source_records[j].kind==VM_NATIVE_PREDECESSOR_BORROWED &&
                pa==source_records[j].phys)
                panic("VM: clone received file cache frame");
        for (size_t j=0;j<done;++j)
            if (pa==pages[j].phys)
                panic("VM: clone received duplicate child frame");
        r=sys_datacopy(parent->vm_endpoint,source.va,SELF,(vir_bytes)alias,VM_PAGE_SIZE);
        if (r!=OK) {
            vm_freepages((vir_bytes)alias,1);
            goto failed;
        }
        if (detach_pages((vir_bytes)alias,1)!=pa)
            panic("VM: clone alias retirement");
        u32_t flags=PTF_PRESENT|PTF_USER;
        if (source.prot&VM_PT64_WRITE) flags|=PTF_WRITE;
        if (source.prot&VM_PT64_EXEC) flags|=PTF_EXEC;
        r=pt_writemap(NULL,child,source.va,pa,VM_PAGE_SIZE,flags,0);
        if (r!=OK) {
            free_mem(pa/VM_PAGE_SIZE,1);
            goto failed;
        }
        pages[done++]=(struct pt64_vm_boot_page){source.va,pa,source.prot};
        struct vm_pt64_mapping leaf;
        if (vm_pt64_lookup(&child->pt_tree,source.va,&leaf)!=VM_PT64_OK ||
            leaf.phys!=pa || leaf.prot!=source.prot) {
            r=EFAULT;
            goto failed;
        }
    }
    *count=done;
    return OK;
failed:
    pt_discard_boot_clone(child,pages,done);
    return r;
}

/* Independently retain the predecessor for each admitted process until
 * normal exit. The single in-flight staging record is still serialized. */
static struct retired_exec_slot {
    struct vmproc image;
    int valid;
    size_t journal_count;
    endpoint_t journal_endpoint;
    phys_bytes journal_root,journal_new_root;
    uint64_t journal_transaction;
} retired_execs[NR_PROCS];
static uint64_t native_exec_transaction;

/* A bounded, process-shared journal. Independent retired images consume
 * only their actual record count; no allocation is needed after commit.
 * Zero owner tags are free; nonzero tags identify an ordinary VM slot.
 * The VM main loop serializes reservation, comparison and release. */
#define NATIVE_RETIRED_JOURNAL_PAGES (4u*PT64_BOOT_BIND_PAGES)
_Static_assert(NR_PROCS<65535u,"retired journal owner capacity");
static struct vm_native_predecessor_page retired_journal[NATIVE_RETIRED_JOURNAL_PAGES];
static uint16_t retired_journal_owner[NATIVE_RETIRED_JOURNAL_PAGES];

static int native_retired_journal_reserve(int slot,endpoint_t endpoint,
    phys_bytes root,const struct vm_native_predecessor_page *pages,size_t count)
{
    if (slot<NR_BOOT_MODULES || slot>=NR_PROCS || !pages || !count ||
        count>PT64_BOOT_BIND_PAGES || !root || root%VM_PAGE_SIZE ||
        root>=MINIX_AMD64_BOOT_ALLOC_LIMIT || vmproc[slot].vm_slot!=slot ||
        vmproc[slot].vm_endpoint!=endpoint) return EINVAL;
    struct retired_exec_slot *record=&retired_execs[slot];
    if (record->valid || record->journal_count) return EBUSY;
    uint16_t owner=slot+1;
    size_t available=0;
    for (size_t i=0;i<NATIVE_RETIRED_JOURNAL_PAGES;++i) {
        if (retired_journal_owner[i]==owner) return EFAULT;
        if (!retired_journal_owner[i]) ++available;
    }
    if (available<count) return ENOMEM;
    size_t copied=0;
    for (size_t i=0;i<NATIVE_RETIRED_JOURNAL_PAGES && copied<count;++i) {
        if (retired_journal_owner[i]) continue;
        retired_journal[i]=pages[copied++];
        retired_journal_owner[i]=owner;
    }
    record->journal_count=count;
    record->journal_endpoint=endpoint;
    record->journal_root=root;
    return OK;
}

static int native_retired_journal_matches(int slot,endpoint_t endpoint,
    phys_bytes root,const struct vm_native_predecessor_page *pages,size_t count)
{
    if (slot<NR_BOOT_MODULES || slot>=NR_PROCS || !pages || !count ||
        count>PT64_BOOT_BIND_PAGES) return EINVAL;
    const struct retired_exec_slot *record=&retired_execs[slot];
    if (!record->valid || record->journal_count!=count ||
        record->journal_endpoint!=endpoint || record->journal_root!=root)
        return EFAULT;
    uint16_t owner=slot+1;
    size_t found=0;
    for (size_t i=0;i<NATIVE_RETIRED_JOURNAL_PAGES;++i) {
        if (retired_journal_owner[i]!=owner) continue;
        if (found>=count) return EFAULT;
        const struct vm_native_predecessor_page *a=&retired_journal[i];
        const struct vm_native_predecessor_page *b=&pages[found++];
        if (a->va!=b->va || a->phys!=b->phys || a->dev!=b->dev ||
            a->ino!=b->ino || a->file_offset!=b->file_offset ||
            a->prot!=b->prot || a->kind!=b->kind) return EFAULT;
    }
    return found==count?OK:EFAULT;
}

static int native_retired_journal_release(int slot)
{
    if (slot<NR_BOOT_MODULES || slot>=NR_PROCS) return EINVAL;
    struct retired_exec_slot *record=&retired_execs[slot];
    uint16_t owner=slot+1;
    size_t found=0;
    for (size_t i=0;i<NATIVE_RETIRED_JOURNAL_PAGES;++i)
        if (retired_journal_owner[i]==owner) ++found;
    if (!found || found!=record->journal_count) return EFAULT;
    for (size_t i=0;i<NATIVE_RETIRED_JOURNAL_PAGES;++i) {
        if (retired_journal_owner[i]!=owner) continue;
        memset(&retired_journal[i],0,sizeof(retired_journal[i]));
        retired_journal_owner[i]=0;
    }
    record->journal_count=0;
    record->journal_endpoint=NONE;
    record->journal_root=0;
    record->journal_new_root=0;
    record->journal_transaction=0;
    return OK;
}

/* A retired image remains a metadata owner while map_free_proc removes
 * its regions. Never use this accessor for live endpoint or root calls. */
const struct vmproc *
pt_native_retired_metadata_at(size_t slot)
{
    if (slot<NR_BOOT_MODULES || slot>=NR_PROCS || !retired_execs[slot].valid)
        return NULL;
    const struct vmproc *image=&retired_execs[slot].image;
    assert(image->vm_slot==(int)slot && (image->vm_flags&VMF_INUSE) &&
        !image->vm_boot);
    return image;
}

static struct {
    struct vmproc vmp;
    struct pt64_exec_bind bind;
    struct pt64_vm_boot_heap heap;
    endpoint_t target;
    int prepared;
} exec_pending;

/* All fallible metadata preparation takes place before kernel commit. */
int
pt_commit_boot_fork(struct vmproc *parent, struct vmproc *child)
{
    static struct pt64_fork_bind req;
    static struct vm_pt64_user_page inventory[PT64_BOOT_BIND_PAGES];
    static struct pt64_vm_boot_page retained[PT64_BOOT_BIND_PAGES];
    if (!parent || !child || child->vm_slot<NR_BOOT_MODULES ||
        child->vm_slot>=NR_PROCS || child!=&vmproc[child->vm_slot] ||
        child->vm_endpoint!=NONE || child->vm_boot ||
        retired_execs[child->vm_slot].valid ||
        child->vm_pt.state!=PT64_VM_EMPTY) return EINVAL;
    if (parent->vm_slot>=NR_BOOT_MODULES && vfs_image_busy(parent->vm_endpoint))
        return EBUSY;
    size_t count;
    memset(&req,0,sizeof(req));
    int r=pt_clone_boot_root(parent,&child->vm_pt,req.pages,
        PT64_BOOT_BIND_PAGES,&count);
    if (r!=OK) return r;
    size_t retained_count=count;
    memcpy(retained,req.pages,count*sizeof(*retained));
    for (size_t i=0;i<count;++i)
        inventory[i]=(struct vm_pt64_user_page){req.pages[i].va,
            req.pages[i].phys,req.pages[i].prot};
    /* RS's detached heap inventory is a separate boot-service path.
     * Ordinary fork copies retain virtual region boundaries and the
     * anonymous origin while initially staging construction-tree-owned
     * frames. Transfer the ordinary anonymous payload before commit. */
    r=parent==&vmproc[RS_PROC_NR] ? map_boot_regions_add(child,inventory,count) :
        map_fork_regions_add(parent,child,inventory,count);
    if (r!=OK) goto discard;
    if (parent!=&vmproc[RS_PROC_NR]) {
        r=map_fork_regions_transfer(child,req.pages,count,retained,&retained_count);
        if (r!=OK) goto regions;
    }
    struct private_pt *slot=private_slot(&child->vm_pt);
    if (!slot) { r=EFAULT; goto regions; }
    req.child_slot=child->vm_slot;
    req.count=count;
    message m;
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=parent->vm_endpoint;
    m.SVMCTL_PARAM=VMCTL_AMD64_FORK_COMMIT;
    m.SVMCTL_PTROOT_V=&req;
    m.SVMCTL_VALUE=sizeof(req);
    r=_kernel_call(SYS_VMCTL,&m);
    if (r!=OK) goto regions;
    child->vm_endpoint=m.SVMCTL_WHO;
    vir_bytes mail=(vir_bytes)m.SVMCTL_PTROOT_V;
    vmctl_pdbr_t root=0;
    if (_ENDPOINT_P(child->vm_endpoint)!=child->vm_slot ||
        sys_vmctl_get_pdbr(child->vm_endpoint,&root)!=OK || !root ||
        root==child->vm_pt.pt_tree.root.phys || (root&(VM_PAGE_SIZE-1)) ||
        root>=MINIX_AMD64_BOOT_ALLOC_LIMIT || pt64_vm_seal(&child->vm_pt)!=OK)
        panic("VM: cannot record native fork root");
    slot->kernel_root=root;
    slot->kernel_endpoint=child->vm_endpoint;
    slot->fork_root=1;
    if (pt_checkrange(&child->vm_pt,mail,sizeof(message),1)!=OK ||
        pt_checkrange(&parent->vm_pt,mail,sizeof(message),1)!=OK)
        panic("VM: native fork reply buffer");
    return OK;
regions:
    map_fork_regions_discard(child);
discard:
    pt_discard_boot_clone(&child->vm_pt,retained,retained_count);
    return r;
}

/* Two images may refer to a common file page without sharing ownership of
 * any private frame. Compare validated records, not just physical numbers.
 * Holes do not refer to a physical frame. */
static int native_retirement_inventories_compatible(
    const struct vm_native_predecessor_page *first,size_t first_count,
    const struct vm_native_predecessor_page *second,size_t second_count)
{
    for (size_t i=0;i<first_count;++i) {
        const struct vm_native_predecessor_page *a=&first[i];
        if (a->kind==VM_NATIVE_PREDECESSOR_FILE_HOLE) continue;
        for (size_t j=0;j<second_count;++j) {
            const struct vm_native_predecessor_page *b=&second[j];
            if (b->kind==VM_NATIVE_PREDECESSOR_FILE_HOLE || a->phys!=b->phys)
                continue;
            if (a->kind!=VM_NATIVE_PREDECESSOR_BORROWED ||
                b->kind!=VM_NATIVE_PREDECESSOR_BORROWED ||
                a->dev!=b->dev || a->ino!=b->ino || a->file_offset!=b->file_offset)
                return EFAULT;
        }
    }
    return OK;
}

/* Inventory the pinned construction image and every ordinary region.
 * No object is mutated before complete validation. Independently checked
 * kernel receipts still gate the later release of either address space. */
static int
pt_release_image_preflight(struct vmproc *image,endpoint_t endpoint,
    struct pt64_vm_boot_page *pages,size_t *count,
    struct vm_native_predecessor_page *frames,size_t *frame_count,int compare)
{
    static struct vm_pt64_user_page snapshot[PT64_BOOT_BIND_PAGES];
    static struct vm_native_predecessor_page current[PT64_BOOT_BIND_PAGES];
    struct private_pt *slot=private_slot(&image->vm_pt);
    size_t pinned,total;
    if (!slot || image->vm_pt.state!=PT64_VM_SEALED ||
        image->vm_endpoint!=endpoint || slot->kernel_endpoint!=endpoint ||
        !slot->kernel_root || vm_pt64_snapshot_user(&image->vm_pt.pt_tree,
        boot_region_seen,__arraycount(boot_region_seen),slot->arena.count,
        snapshot,__arraycount(snapshot),&pinned)!=VM_PT64_OK || !pinned)
        return EFAULT;
    if (map_native_predecessor_inventory(image,snapshot,pinned,current,&total,
            __arraycount(current))!=OK || !total || total>__arraycount(current))
        return EFAULT;
    const int retired=image->vm_slot>=NR_BOOT_MODULES && image->vm_slot<NR_PROCS &&
        image==&retired_execs[image->vm_slot].image;
    if (retired && native_retired_journal_matches(image->vm_slot,endpoint,
            slot->kernel_root,current,total)!=OK) return EFAULT;
    for (size_t i=0;i<pinned;i++)
        pages[i]=(struct pt64_vm_boot_page){snapshot[i].va,snapshot[i].phys,
            snapshot[i].prot};
    int files=0;
    for (size_t i=0;i<total;++i)
        if (current[i].kind!=VM_NATIVE_PREDECESSOR_PINNED &&
            current[i].kind!=VM_NATIVE_PREDECESSOR_ANON) files=1;
    if (!files) {
        /* Retain the proven exclusive cross-check for ordinary images. */
        size_t exclusive=pinned;
        if (map_retired_exec_inventory(image,snapshot,&exclusive,
                __arraycount(snapshot),1)!=OK || exclusive!=total) return EFAULT;
        for (size_t i=0;i<total;++i)
            if (current[i].va!=snapshot[i].va || current[i].phys!=snapshot[i].phys ||
                current[i].prot!=snapshot[i].prot) return EFAULT;
    } else if (!retired && !(image->vm_flags&VMF_EXITING)) {
        /* A live successor is only being compared, not released. Its
         * borrowed leaves must match the live kernel root. An exiting
         * image has already lost its root and will instead be compared
         * against the exact kernel-owned exit journal before release. */
        if (pt_verify_native_predecessor_files(image,current,total)!=OK)
            return EFAULT;
    }
    if (compare) {
        if (native_retirement_inventories_compatible(frames,*frame_count,
                current,total)!=OK) return EFAULT;
    } else {
        memcpy(frames,current,total*sizeof(*frames));
        *frame_count=total;
    }
    *count=pinned;
    return OK;
}

/* The kernel has already retired this exact address space. The regular
 * region allocator owns anonymous frames; the construction inventory
 * owns the pinned ELF/stack/heap frames. Keep those owners separate. */
static void
pt_release_image(struct vmproc *image,struct pt64_vm_boot_page *pages,
    size_t count)
{
    struct private_pt *slot=private_slot(&image->vm_pt);
    if (!slot) panic("VM: native exec image owner lost");
    image->vm_pt.state=PT64_VM_INACTIVE;
    if (map_free_proc(image)!=OK || image->vm_total)
        panic("VM: native exec region release");
    pt_discard_boot_clone(&image->vm_pt,pages,count);
    slot->kernel_endpoint=NONE;
    slot->kernel_root=0;
    slot->fork_root=0;
}

/* Natively completed predecessor receipt, separate from the exit receipt.
 * It contains only the scalar identities already bound by the journal. */
/* Derive the scalar retirement receipt from the journal's actual typed
 * records. File holes own no resident frame; each borrowed leaf counts
 * as a reference but not an owned frame. The kernel still independently
 * checks every count against its completed transaction. */
static int native_retired_journal_counts(const struct retired_exec_slot *record,
    uint32_t *resident, uint32_t *owned, uint32_t *borrowed)
{
    const int slot=record->image.vm_slot;
    if (slot<NR_BOOT_MODULES || slot>=NR_PROCS || record!=&retired_execs[slot] ||
        !record->valid || !record->journal_count ||
        record->journal_count>PT64_BOOT_BIND_PAGES) return EFAULT;
    uint32_t o=0,b=0;
    size_t seen=0;
    for (size_t i=0;i<NATIVE_RETIRED_JOURNAL_PAGES;++i) {
        if (retired_journal_owner[i]!=(uint16_t)(slot+1)) continue;
        if (++seen>record->journal_count) return EFAULT;
        switch (retired_journal[i].kind) {
        case VM_NATIVE_PREDECESSOR_PINNED:
        case VM_NATIVE_PREDECESSOR_ANON:
        case VM_NATIVE_PREDECESSOR_PRIVATE_COW:
            ++o;
            break;
        case VM_NATIVE_PREDECESSOR_BORROWED:
            ++b;
            break;
        case VM_NATIVE_PREDECESSOR_FILE_HOLE:
            break;
        default:
            return EFAULT;
        }
    }
    if (seen!=record->journal_count || !o) return EFAULT;
    *resident=o+b;
    *owned=o;
    *borrowed=b;
    return OK;
}

static int native_exec_receipt(const struct retired_exec_slot *record,
    phys_bytes current_root,int ack)
{
    if (!record->valid || !record->journal_transaction ||
        !record->journal_count || record->journal_count>PT64_BOOT_BIND_PAGES ||
        !record->journal_root || record->journal_new_root!=current_root)
        return EFAULT;
    struct pt64_exec_retirement_receipt_request request={
        .transaction=record->journal_transaction,
        .old_root=record->journal_root,.new_root=record->journal_new_root,
        .ack=ack
    };
    if (native_retired_journal_counts(record,&request.resident_count,
            &request.owned_count,&request.borrowed_count)!=OK) return EFAULT;
    message m;
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=record->journal_endpoint;
    m.SVMCTL_PARAM=VMCTL_AMD64_EXEC_RECEIPT;
    m.SVMCTL_PTROOT_V=&request;
    m.SVMCTL_VALUE=sizeof(request);
    return _kernel_call(SYS_VMCTL,&m);
}

/* Reap only after the sealed successor is usable and the kernel confirms
 * the completed predecessor transaction. The old root is a scalar
 * identity, never a pointer into retired tables. A VM without further
 * traffic can keep one predecessor until exit. */
void
pt_reap_native_exec(void)
{
    static struct pt64_vm_boot_page pages[PT64_BOOT_BIND_PAGES];
    for (int i=NR_BOOT_MODULES;i<NR_PROCS;i++) {
        struct retired_exec_slot *retired=&retired_execs[i];
        if (!retired->valid) continue;
        struct vmproc *vmp=&vmproc[i], *old=&retired->image;
        struct private_pt *live=private_slot(&vmp->vm_pt);
        struct private_pt *prior=private_slot(&old->vm_pt);
        if (!live || !prior || live==prior || vmp->vm_slot!=i ||
            old->vm_slot!=i || vmp->vm_boot || old->vm_boot ||
            vmp->vm_endpoint!=old->vm_endpoint ||
            !(vmp->vm_flags&VMF_INUSE) || (vmp->vm_flags&VMF_EXITING) ||
            vm_dma_has_owner(vmp->vm_endpoint) || live->fork_root ||
            !prior->kernel_root || live->kernel_root==prior->kernel_root ||
            pt_bind(&vmp->vm_pt,vmp)!=OK || !vmp->vm_boot_heap_floor ||
            pt_checkrange(&vmp->vm_pt,vmp->vm_boot_heap_floor,1,0)!=OK)
            continue;
        static struct vm_native_predecessor_page frames[PT64_BOOT_BIND_PAGES];
        size_t count, frame_count;
        if (pt_release_image_preflight(vmp,vmp->vm_endpoint,pages,&count,
                frames,&frame_count,0)!=OK ||
            pt_release_image_preflight(old,vmp->vm_endpoint,pages,&count,
                frames,&frame_count,1)!=OK ||
            native_exec_receipt(retired,live->kernel_root,0)!=OK)
            continue;
        const phys_bytes current_root=live->kernel_root;
        pt_release_image(old,pages,count);
        if (native_exec_receipt(retired,current_root,1)!=OK)
            panic("VM: native predecessor receipt acknowledgment");
        if (native_retired_journal_release(i)!=OK)
            panic("VM: native predecessor journal release");
        memset(retired,0,sizeof(*retired));
    }
}

static int
native_exit_receipt(endpoint_t endpoint, phys_bytes root,int ack,
    const struct vm_native_predecessor_page *frames,size_t count)
{
    static struct pt64_exit_retirement_request req;
    message m;
    if (!frames || !count || count>PT64_BOOT_BIND_PAGES || !root ||
        (ack!=0 && ack!=1)) return EINVAL;
    memset(&req,0,sizeof(req));
    req.root=root;
    req.ack=ack;
    for (size_t i=0;i<count;++i) {
        const struct vm_native_predecessor_page *p=&frames[i];
        unsigned char role;
        switch (p->kind) {
        case VM_NATIVE_PREDECESSOR_FILE_HOLE:
            continue;
        case VM_NATIVE_PREDECESSOR_BORROWED:
            role=PT64_EXEC_PREVIOUS_BORROWED;
            break;
        case VM_NATIVE_PREDECESSOR_PINNED:
        case VM_NATIVE_PREDECESSOR_ANON:
        case VM_NATIVE_PREDECESSOR_PRIVATE_COW:
            role=PT64_EXEC_PREVIOUS_OWNED;
            break;
        default:
            return EFAULT;
        }
        req.pages[req.count]=(struct pt64_vm_boot_page){p->va,p->phys,p->prot};
        req.role[req.count++]=role;
    }
    if (!req.count) return EFAULT;
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=endpoint;
    m.SVMCTL_PARAM=VMCTL_AMD64_EXIT_RECEIPT;
    m.SVMCTL_PTROOT_V=&req;
    m.SVMCTL_VALUE=sizeof(req);
    int r=_kernel_call(SYS_VMCTL,&m);
    memset(&req,0,sizeof(req));
    return r;
}

/* PM sends VM_EXIT after SYS_CLEAR. Do not treat delivery alone as proof
 * the kernel detached this generation's exact live root. A predecessor
 * was already retired by final SYS_EXEC. Validate both inventories and
 * check the kernel receipt before freeing either, then acknowledge only
 * after release. The kernel prevents reusing the endpoint slot until ack. */
int
pt_release_user_root(struct vmproc *vmp)
{
    static struct pt64_vm_boot_page pages[2][PT64_BOOT_BIND_PAGES];
    static struct vm_native_predecessor_page frames[PT64_BOOT_BIND_PAGES];
    size_t count[2], frame_count;
    if (!vmp || vmp->vm_slot<NR_BOOT_MODULES || vmp->vm_slot>=NR_PROCS ||
        vmp!=&vmproc[vmp->vm_slot] || vmp->vm_boot ||
        !(vmp->vm_flags&VMF_INUSE) || !(vmp->vm_flags&VMF_EXITING) ||
        vm_dma_has_owner(vmp->vm_endpoint) ||
        (exec_pending.prepared && exec_pending.target==vmp->vm_endpoint))
        return EBUSY;
    struct retired_exec_slot *retired=&retired_execs[vmp->vm_slot];
    if (retired->valid && (retired->image.vm_slot!=vmp->vm_slot ||
        retired->image.vm_endpoint!=vmp->vm_endpoint)) return EFAULT;
    struct vmproc *images[2]={vmp,&retired->image};
    size_t n=retired->valid ? 2 : 1;
    struct private_pt *live=private_slot(&vmp->vm_pt);
    struct private_pt *prior=retired->valid ? private_slot(&retired->image.vm_pt) : NULL;
    if (!live || (retired->valid && (!prior || prior==live ||
        prior->kernel_root==live->kernel_root))) return EFAULT;
    for (size_t j=0;j<n;j++)
        if (pt_release_image_preflight(images[j],vmp->vm_endpoint,
            pages[j],&count[j],frames,&frame_count,j!=0)!=OK) return EFAULT;
    const phys_bytes root=live->kernel_root;
    const endpoint_t endpoint=vmp->vm_endpoint;
    int r=native_exit_receipt(endpoint,root,0,frames,frame_count);
    if (r!=OK) return r;
    if (retired->valid && (r=native_exec_receipt(retired,root,0))!=OK)
        return r;
    for (size_t j=0;j<n;j++)
        pt_release_image(images[j],pages[j],count[j]);
    if (retired->valid) {
        if (native_exec_receipt(retired,root,1)!=OK)
            panic("VM: native predecessor receipt exit acknowledgment");
        if (native_retired_journal_release(vmp->vm_slot)!=OK)
            panic("VM: native predecessor journal exit release");
        memset(retired,0,sizeof(*retired));
    }
    if (native_exit_receipt(endpoint,root,1,frames,frame_count)!=OK)
        panic("VM: native exit release acknowledgement failed");
    return OK;
}

struct native_exec_reader {
    cp_grant_id_t grant;
    size_t bytes;
    endpoint_t target;
    endpoint_t source;
};

/* Single-threaded VM image construction workspace. No file or frame grant
 * survives the synchronous request. Neither transaction retains these buffers. */
static _Alignas(16) char native_image_header[10*VM_PAGE_SIZE],
    native_image_frame[MINIX_NATIVE_EXEC_STACK_MAX];
static struct libexec_native_image_plan native_image_plan;
static struct pt64_vm_boot_page native_image_pages[PT64_BOOT_BIND_PAGES];

static int
native_exec_read(void *arg, off_t off, unsigned char *dst, size_t n)
{
    const struct native_exec_reader *reader=arg;
    if (off<0 || (uint64_t)off>reader->bytes ||
        n>reader->bytes-(size_t)off) return EINVAL;
    return sys_safecopyfrom(reader->source,reader->grant,(vir_bytes)off,
        (vir_bytes)dst,n);
}

static int
native_exec_detach(void *arg, phys_bytes pa, unsigned char *alias)
{
    const struct native_exec_reader *reader=arg;
    vir_bytes va=(vir_bytes)alias;
    if (va<VM_OWN_MMAPBASE || va>=VM_OWN_MMAPTOP ||
        (va&(VM_PAGE_SIZE-1))) return EINVAL;
    size_t i=(va-VM_OWN_MMAPBASE)/VM_PAGE_SIZE;
    if (backing[i]!=pa || !pa) return EFAULT;
    message m;
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=reader->target;
    m.SVMCTL_PARAM=VMCTL_AMD64_EXEC_DETACH;
    m.SVMCTL_PTROOT_V=alias;
    m.SVMCTL_PTROOT=pa;
    m.SVMCTL_VALUE=1;
    int r=_kernel_call(SYS_VMCTL,&m);
    if (r!=OK) return r;
    backing[i]=0;
    --self_pages;
    return OK;
}

static int
native_exec_abort_receipts(endpoint_t ep)
{
    message m;
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=ep;
    m.SVMCTL_PARAM=VMCTL_AMD64_EXEC_ABORT;
    return _kernel_call(SYS_VMCTL,&m);
}

/* Both callers pass their own fixed identity, never an endpoint contained
 * in the grant descriptor. Kernel safecopy still validates each direct
 * grant independently, even if a file read fails partway through. */
static int
native_image_input(endpoint_t source, endpoint_t target, cp_grant_id_t grant,
    struct minix_native_exec_stage *request, struct native_exec_reader *reader,
    struct exec_info *ex)
{
    int r=sys_safecopyfrom(source,grant,0,(vir_bytes)request,sizeof(*request));
    if (r!=OK) return r;
    if (!GRANT_VALID(request->file_grant) || !GRANT_VALID(request->frame_grant) ||
        !request->file_size || request->file_size>MINIX_NATIVE_EXEC_FILE_MAX ||
        !request->frame_size || request->frame_size>sizeof(native_image_frame) ||
        request->stack_top!=kernel_boot_info.user_sp) return EINVAL;
    *reader=(struct native_exec_reader){request->file_grant,request->file_size,
        target,source};
    memset(ex,0,sizeof(*ex));
    ex->hdr=native_image_header;
    ex->hdr_len=request->file_size<sizeof(native_image_header) ?
        request->file_size : sizeof(native_image_header);
    ex->filesize=(off_t)request->file_size;
    ex->stack_high=request->stack_top;
    _Static_assert(PT64_NATIVE_EXEC_STACK_BYTES>MINIX_NATIVE_EXEC_STACK_MAX,
        "native runtime stack must exceed argument frame capacity");
    ex->stack_size=PT64_NATIVE_EXEC_STACK_BYTES;
    r=native_exec_read(reader,0,(unsigned char *)native_image_header,ex->hdr_len);
    if (r!=OK) return r;
    return sys_safecopyfrom(source,request->frame_grant,0,
        (vir_bytes)native_image_frame,request->frame_size);
}

/* Construct a real independent image, not a clone of privileged RS.
 * Until kernel service admission has a separate ownership receipt, no
 * process record or root is published. Every request (including a lost
 * reply) leaves no private root, detached frame, or executable grant. */
int
pt_stage_native_rs_image(struct vmproc *rs, cp_grant_id_t grant,
    int requested_slot, size_t *released)
{
    _Static_assert(MINIX_NATIVE_RS_RELEASE_MAX_PAGES==PT64_BOOT_BIND_PAGES,
        "release receipt must match detached inventory bound");
    if (!released) return EINVAL;
    *released=0;
    if (!vm_native_rs_image(rs) || rs->vm_pt.state!=PT64_VM_SEALED)
        return EPERM;
    if (!GRANT_VALID(grant)) return EINVAL;
    if (exec_pending.prepared) return EBUSY;

    /* Observe a genuinely unused dynamic VM slot only for construction
     * metadata geometry. It is not reserved, enrolled or modified by this
     * synchronous validation pass. Do not copy any live RS state. */
    int slotno=requested_slot;
    if (slotno==-1) {
        for (slotno=NR_BOOT_MODULES; slotno<NR_PROCS; ++slotno)
            if (!(vmproc[slotno].vm_flags&VMF_INUSE) &&
                vmproc[slotno].vm_pt.state==PT64_VM_EMPTY) break;
    }
    if (slotno<NR_BOOT_MODULES || slotno>=NR_PROCS ||
        (vmproc[slotno].vm_flags&VMF_INUSE) ||
        vmproc[slotno].vm_pt.state!=PT64_VM_EMPTY) return EAGAIN;

    struct minix_native_exec_stage request;
    struct native_exec_reader reader;
    struct exec_info ex;
    int r=native_image_input(RS_PROC_NR,NONE,grant,&request,&reader,&ex);
    if (r!=OK) return r;
    struct vmproc image={0};
    image.vm_slot=slotno;
    image.vm_endpoint=NONE;
    image.vm_flags=VMF_INUSE;
    region_init(&image.vm_regions_avl);
    struct pt64_vm_boot_service next;
    struct pt64_vm_boot_heap heap;
    r=pt_new(&image.vm_pt);
    if (r!=OK) return r;
    const struct pt64_vm_boot_ops ops={service_alloc,service_detach,service_free,
        native_exec_read};
    r=pt64_vm_load_exec_image_heap(&image.vm_pt,&ex,&ops,&reader,&native_image_plan,
        native_image_pages,PT64_BOOT_BIND_PAGES,native_image_frame,
        request.frame_size,request.ps_strings,&next,PT64_NATIVE_EXEC_HEAP_BYTES,&heap);
    if (r!=OK) {
        pt_free(&image.vm_pt);
        return r;
    }
    const size_t count=next.image.page_count;
    static struct vm_pt64_user_page inventory[PT64_BOOT_BIND_PAGES];
    static struct vm_pt64_page seen[TABLE_PAGES];
    struct private_pt *slot=private_slot(&image.vm_pt);
    size_t observed;
    /* Use the same independently walked and sorted resident inventory
     * as the normal native exec page-to-region preparation. The detached
     * tree owns all payload frames; region metadata must never free them. */
    if (!slot || vm_pt64_snapshot_user(&image.vm_pt.pt_tree,seen,__arraycount(seen),
        slot->arena.count,inventory,__arraycount(inventory),&observed)!=VM_PT64_OK ||
        observed!=count || !count) { r=EFAULT; goto discard; }
    r=map_exec_regions_add(&image,inventory,count);
    if (r!=OK) goto discard;
    image.vm_boot_heap_floor=image.vm_boot_heap_brk=heap.floor;
    image.vm_boot_heap_limit=heap.limit;
    /* The logical break starts at the ELF's actual (possibly unaligned)
     * data end. Only the following aligned pages form the fixed reserve. */
    const vir_bytes pad=(VM_PAGE_SIZE-(heap.floor&(VM_PAGE_SIZE-1)))&
        (VM_PAGE_SIZE-1);
    if (image.vm_total!=count*VM_PAGE_SIZE || image.vm_endpoint!=NONE ||
        image.vm_boot || heap.limit<heap.floor ||
        (heap.floor ? heap.limit-heap.floor!=PT64_NATIVE_EXEC_HEAP_BYTES+pad :
            heap.limit!=0)) {
        r=EFAULT;
        goto clear;
    }
    printf("VM: independent native RS service regions prepared (%u pages)\n",
        (unsigned)count);
    r=OK;
clear:
    map_boot_regions_clear(&image);
discard:
    pt_discard_boot_clone(&image.vm_pt,native_image_pages,count);
    if (r!=OK) return r;
    *released=count;
    printf("VM: independent native RS service image released (%u pages)\n",
        (unsigned)count);
    /* Unlike ordinary VFS exec, service admission requires new PM/kernel
     * ownership and authorization. Never pass a staged image to srv_fork. */
    return ENOTSUP;
}

/* Prepare the complete static file, private heap, stack and VM metadata,
 * while the old live image remains authoritative. */
int
pt_stage_native_exec(struct vmproc *vmp, cp_grant_id_t grant,
    vir_bytes *pc, vir_bytes *sp)
{
    static struct vm_pt64_user_page inventory[PT64_BOOT_BIND_PAGES];
    static struct vm_pt64_page seen[TABLE_PAGES];
    if (!vmp || !pc || !sp || vmp->vm_slot<NR_BOOT_MODULES ||
        vmp->vm_slot>=NR_PROCS || vmp!=&vmproc[vmp->vm_slot] || vmp->vm_boot ||
        !(vmp->vm_flags&VMF_INUSE) || (vmp->vm_flags&VMF_EXITING) ||
        vmp->vm_pt.state!=PT64_VM_SEALED || !GRANT_VALID(grant) ||
        exec_pending.prepared || retired_execs[vmp->vm_slot].valid) return EINVAL;
    struct minix_native_exec_stage request;
    struct native_exec_reader reader;
    struct exec_info ex;
    int r=native_image_input(VFS_PROC_NR,vmp->vm_endpoint,grant,&request,&reader,&ex);
    if (r!=OK) return r;
    r=vfs_image_transition_begin(vmp->vm_endpoint);
    if (r!=OK) return r;
    memset(&exec_pending,0,sizeof(exec_pending));
    exec_pending.target=vmp->vm_endpoint;
    struct vmproc *child=&exec_pending.vmp;
    *child=*vmp;
    memset(&child->vm_pt,0,sizeof(child->vm_pt));
    child->vm_endpoint=NONE;
    child->vm_flags=VMF_INUSE;
    child->vm_total=child->vm_total_max=0;
    child->vm_region_top=0;
    child->vm_minor_page_fault=child->vm_major_page_fault=0;
    region_init(&child->vm_regions_avl);
    r=pt_new(&child->vm_pt);
    if (r!=OK) goto unblock;
    const struct pt64_vm_boot_ops ops={service_alloc,native_exec_detach,service_free,
        native_exec_read};
    struct pt64_vm_boot_service *next=&exec_pending.bind.service;
    r=pt64_vm_load_exec_image_heap(&child->vm_pt,&ex,&ops,&reader,&native_image_plan,native_image_pages,
        PT64_BOOT_BIND_PAGES,native_image_frame,request.frame_size,request.ps_strings,next,
        PT64_NATIVE_EXEC_HEAP_BYTES,&exec_pending.heap);
    if (r!=OK) {
        pt_free(&child->vm_pt);
        if (native_exec_abort_receipts(vmp->vm_endpoint)!=OK)
            panic("VM: native exec stage rollback not confirmed");
        goto unblock;
    }
    const size_t count=next->image.page_count;
    struct private_pt *slot=private_slot(&child->vm_pt);
    size_t observed;
    if (!slot || vm_pt64_snapshot_user(&child->vm_pt.pt_tree,seen,__arraycount(seen),
        slot->arena.count,inventory,__arraycount(inventory),&observed)!=VM_PT64_OK ||
        observed!=count) { r=EFAULT; goto discard; }
    for (size_t i=0;i<count;++i)
        exec_pending.bind.pages[i]=(struct pt64_vm_boot_page){inventory[i].va,
            inventory[i].phys,inventory[i].prot};
    r=map_exec_regions_add(child,inventory,count);
    if (r!=OK) goto discard;
    child->vm_boot_heap_floor=child->vm_boot_heap_brk=exec_pending.heap.floor;
    child->vm_boot_heap_limit=exec_pending.heap.limit;
    exec_pending.prepared=1;
#ifdef MINIX_AMD64_EXEC_STAGE_TRIAL
    r=pt_abort_native_exec(vmp);
    if (r!=OK) return r;
    printf("VM: native exec image and caller stack verified, detached pages released (%u pages)\n",
        (unsigned)count);
    return ENOTSUP;
#else
    *pc=next->image.pc;
    *sp=next->sp;
    return OK;
#endif
discard:
    if (native_exec_abort_receipts(vmp->vm_endpoint)!=OK)
        panic("VM: native exec inventory rollback not confirmed");
    pt_discard_boot_clone(&child->vm_pt,native_image_pages,count);
unblock:
    if (vfs_image_transition_end(vmp->vm_endpoint)!=OK)
        panic("VM: native exec stage callback barrier");
    memset(&exec_pending,0,sizeof(exec_pending));
    return r;
}

int
pt_abort_native_exec(struct vmproc *vmp)
{
    if (!vmp || !exec_pending.prepared ||
        exec_pending.target!=vmp->vm_endpoint) return EINVAL;
    if (!vfs_image_transition_held(vmp->vm_endpoint)) return EFAULT;
    int r=native_exec_abort_receipts(vmp->vm_endpoint);
    if (r!=OK) return r;
    map_boot_regions_clear(&exec_pending.vmp);
    pt_discard_boot_clone(&exec_pending.vmp.vm_pt,exec_pending.bind.pages,
        exec_pending.bind.service.image.page_count);
    if (vfs_image_transition_end(vmp->vm_endpoint)!=OK)
        panic("VM: native exec abort callback barrier");
    memset(&exec_pending,0,sizeof(exec_pending));
    return OK;
}

int
pt_commit_native_exec(struct vmproc *vmp)
{
    if (!vmp || vmp->vm_slot<NR_BOOT_MODULES || vmp->vm_slot>=NR_PROCS ||
        vmp!=&vmproc[vmp->vm_slot] || vmp->vm_boot ||
        !(vmp->vm_flags&VMF_INUSE) || (vmp->vm_flags&VMF_EXITING) ||
        !exec_pending.prepared || retired_execs[vmp->vm_slot].valid ||
        exec_pending.target!=vmp->vm_endpoint ||
        vmp->vm_pt.state!=PT64_VM_SEALED) return EINVAL;
    if (!vfs_image_transition_held(vmp->vm_endpoint)) return EBUSY;
    /* Revalidate all old region references before kernel publication. The
     * image remains live on every failure, including anonymous metadata. */
    static struct vm_pt64_user_page old_pages[PT64_BOOT_BIND_PAGES];
    size_t old_count;
    struct private_pt *oldslot=private_slot(&vmp->vm_pt);
    if (!oldslot || vm_dma_has_owner(vmp->vm_endpoint) ||
        pt_boot_region_snapshot(vmp,&old_count)!=OK || !old_count) return EFAULT;
    memcpy(old_pages,boot_region_snapshot,old_count*sizeof(*old_pages));
    static struct vm_native_predecessor_page predecessor[PT64_BOOT_BIND_PAGES];
    size_t predecessor_count;
    if (map_native_predecessor_inventory(vmp,old_pages,old_count,predecessor,
            &predecessor_count,__arraycount(predecessor))!=OK ||
        pt_verify_native_predecessor_files(vmp,predecessor,predecessor_count)!=OK)
        return EFAULT;
    int files=0;
    for (size_t i=0;i<predecessor_count;++i)
        if (predecessor[i].kind!=VM_NATIVE_PREDECESSOR_PINNED &&
            predecessor[i].kind!=VM_NATIVE_PREDECESSOR_ANON) files=1;
    if (!files) {
        /* Preserve the independent exclusive check for ordinary images. */
        if (map_exec_fork_inventory(vmp,old_pages,&old_count,__arraycount(old_pages))!=OK ||
            pt_native_predecessor_matches_exclusive(predecessor,predecessor_count,
                old_pages,old_count)!=OK) return EFAULT;
    }
    size_t resident;
    if (native_predecessor_exec_projection(predecessor,predecessor_count,
            exec_pending.bind.previous,exec_pending.bind.previous_role,
            __arraycount(exec_pending.bind.previous),&resident)!=OK) return EFAULT;
    exec_pending.bind.previous_count=resident;
    exec_pending.bind.previous_root=oldslot->kernel_root;
    struct vmproc *child=&exec_pending.vmp;
    struct private_pt *slot=private_slot(&child->vm_pt);
    if (!slot || slot->kernel_root || child->vm_pt.state!=PT64_VM_INACTIVE)
        return EFAULT;
    message m;
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=vmp->vm_endpoint;
    m.SVMCTL_PARAM=VMCTL_AMD64_EXEC_COMMIT;
    m.SVMCTL_PTROOT_V=&exec_pending.bind;
    m.SVMCTL_VALUE=sizeof(exec_pending.bind);
    if (native_exec_transaction==UINT64_MAX) return EOVERFLOW;
    int r=native_retired_journal_reserve(vmp->vm_slot,vmp->vm_endpoint,
        oldslot->kernel_root,predecessor,predecessor_count);
    if (r!=OK) return r;
    exec_pending.bind.transaction=++native_exec_transaction;
    struct retired_exec_slot *retired=&retired_execs[vmp->vm_slot];
    retired->journal_transaction=exec_pending.bind.transaction;
    r=_kernel_call(SYS_VMCTL,&m);
    if (r!=OK) {
        if (native_retired_journal_release(vmp->vm_slot)!=OK)
            panic("VM: native predecessor journal rollback");
        return r;
    }
    vmctl_pdbr_t root=0;
    /* The kernel now owns the new root and keeps the process inhibited.
     * GET_PDBR is allowed while inhibited; normal range checks resume
     * only after PM's ordinary final exec syscall. */
    if (sys_vmctl_get_pdbr(vmp->vm_endpoint,&root)!=OK || !root ||
        root==child->vm_pt.pt_tree.root.phys || (root&(VM_PAGE_SIZE-1)) ||
        root>=MINIX_AMD64_BOOT_ALLOC_LIMIT || pt64_vm_seal(&child->vm_pt)!=OK)
        panic("VM: native exec root publication");
    slot->kernel_root=root;
    slot->kernel_endpoint=vmp->vm_endpoint;
    /* Keep all old metadata and private tables until the final register
     * publication is independently proven by the existing root checks. */
    retired->journal_new_root=root;
    retired->image=*vmp;
    map_exec_regions_reparent(&retired->image);
    *vmp=*child;
    vmp->vm_endpoint=exec_pending.target;
    map_exec_regions_reparent(vmp);
    /* Count this predecessor only after the active record stops owning
     * its regions. The VM main loop serializes this metadata move. */
    retired->valid=1;
    if (vfs_image_transition_end(vmp->vm_endpoint)!=OK)
        panic("VM: native exec commit callback barrier");
    memset(&exec_pending,0,sizeof(exec_pending));
    return OK;
}

int
vm_native_exec_anon_owner(struct vmproc *vmp)
{
    endpoint_t ep;
    phys_bytes root;
    if (!vmp || vmp->vm_slot<NR_BOOT_MODULES ||
        vmp->vm_slot>=NR_PROCS || vmp!=&vmproc[vmp->vm_slot] || vmp->vm_boot ||
        !(vmp->vm_flags&VMF_INUSE) || (vmp->vm_flags&VMF_EXITING)) return 0;
    struct private_pt *slot=private_slot(&vmp->vm_pt);
    if (!slot || slot->fork_root ||
        native_pt_target(&vmp->vm_pt,&ep,&root)!=OK || ep!=vmp->vm_endpoint)
        return 0;
    return pt_bind(&vmp->vm_pt,vmp)==OK;
}

/* The committed ordinary fork root owns its detached private pages
 * through the same bounded anonymous region allocator as an exec root.
 * The recorded fork identity and live endpoint/root must still agree. */
static int vm_native_fork_anon_owner(struct vmproc *vmp)
{
    endpoint_t ep;
    phys_bytes root;
    if (!vmp || vmp->vm_slot<NR_BOOT_MODULES ||
        vmp->vm_slot>=NR_PROCS || vmp!=&vmproc[vmp->vm_slot] || vmp->vm_boot ||
        !(vmp->vm_flags&VMF_INUSE) || (vmp->vm_flags&VMF_EXITING) ||
        vmp->vm_pt.state!=PT64_VM_SEALED) return 0;
    struct private_pt *slot=private_slot(&vmp->vm_pt);
    return slot && slot->fork_root &&
        native_pt_target(&vmp->vm_pt,&ep,&root)==OK && ep==vmp->vm_endpoint &&
        pt_bind(&vmp->vm_pt,vmp)==OK;
}

/* The initial ordinary user process has no retired exec image. It is
 * admitted only by its exact static identity and live sealed root. */
int
vm_native_user_anon_owner(struct vmproc *vmp)
{
    if (vmp==&vmproc[INIT_PROC_NR]) {
        endpoint_t ep;
        phys_bytes root;
        return vmp->vm_slot==INIT_PROC_NR && vmp->vm_endpoint==INIT_PROC_NR &&
            vmp->vm_boot && vmp->vm_boot->proc_nr==INIT_PROC_NR &&
            vmp->vm_boot->endpoint==INIT_PROC_NR &&
            (vmp->vm_flags&VMF_INUSE) && !(vmp->vm_flags&VMF_EXITING) &&
            vmp->vm_pt.state==PT64_VM_SEALED &&
            native_pt_target(&vmp->vm_pt,&ep,&root)==OK && ep==INIT_PROC_NR &&
            pt_bind(&vmp->vm_pt,vmp)==OK;
    }
    return vm_native_exec_anon_owner(vmp) || vm_native_fork_anon_owner(vmp);
}

/* Common VM calls this after changes to address mappings. Native UP
 * validates and reloads the current VM root in the kernel; never report
 * success when synchronization is unavailable. */
void
pt_clearmapcache(void)
{
    int r=sys_vmctl(SELF,VMCTL_CLEARMAPCACHE,0);
    if (r!=OK) panic("VMCTL_CLEARMAPCACHE failed: %d",r);
}

/* Common VM preallocates tables before a transfer. This implements the
 * inactive, owned-root operation; active live-update roots still need
 * kernel lifecycle and cross-root synchronization. */
int
pt_ptalloc_in_range(pt_t *pt, vir_bytes start, vir_bytes end,
    u32_t flags, int verify)
{
    static struct vm_pt64_undo undo[TABLE_PAGES*VM_PT64_UNDO_PER_PAGE];
    static struct vm_pt64_page allocated[TABLE_PAGES*VM_PT64_ALLOC_PER_PAGE];
    const struct vm_pt64_workspace space={undo,__arraycount(undo),
        allocated,__arraycount(allocated)};
    if (!owned(pt)) return EBUSY;
    if (!start || end<=start || end>kernel_boot_info.user_end ||
        (flags&~(u32_t)PTF_ALLFLAGS) || (flags&PTF_GLOBAL))
        return EINVAL;
    return pt64_vm_reserve_tables(pt,start,end,verify,&space);
}

/* Present-leaf transfer for two detached VM-owned roots. Preserve the
 * legacy inclusive end below user_end, but never visit the exclusive
 * native user address limit. Payload references are retained by the VM
 * caller: this operation does not allocate, free, or transfer data frames.
 * The native live-update path must still arrange kernel quiescence and
 * frame lifetime before using this operation for running services. */
int
pt_map_in_range(struct vmproc *src_vmp, struct vmproc *dst_vmp,
    vir_bytes start, vir_bytes end)
{
    static struct vm_pt64_page seen[TABLE_PAGES];
    static struct vm_pt64_user_page list[WRITE_PAGES];
    static struct vm_pt64_undo undo[WRITE_PAGES*VM_PT64_UNDO_PER_PAGE];
    static struct vm_pt64_page allocated[WRITE_PAGES*VM_PT64_ALLOC_PER_PAGE];
    const struct vm_pt64_workspace space={undo,__arraycount(undo),
        allocated,__arraycount(allocated)};
    if (!src_vmp || !dst_vmp || src_vmp==dst_vmp) return EINVAL;
    struct pt64_vm_arena *src=owned(&src_vmp->vm_pt);
    struct pt64_vm_arena *dst=owned(&dst_vmp->vm_pt);
    if (!src || !dst) return EBUSY;
    if (src==dst || (src->base<dst->end && dst->base<src->end)) return EINVAL;
    if (!end) end=VM_DATATOP;
    if (!start || ((start|end)&(VM_PAGE_SIZE-1)) || start>end ||
        start>=kernel_boot_info.user_end || end>kernel_boot_info.user_end)
        return EINVAL;
    size_t count=0;
    enum vm_pt64_status status=vm_pt64_snapshot_user(&src_vmp->vm_pt.pt_tree,
        seen,__arraycount(seen),src->count,list,__arraycount(list),&count);
    if (status!=VM_PT64_OK) return status==VM_PT64_NOMEM ? ENOMEM : EFAULT;
    size_t n=0;
    for (size_t i=0;i<count;++i) {
        const struct vm_pt64_user_page p=list[i];
        if (p.va<start || p.va>end || p.va>=kernel_boot_info.user_end) continue;
        if (!p.phys || p.phys>=MINIX_AMD64_BOOT_ALLOC_LIMIT) return EINVAL;
        /* Existing VM mapping policy: no private table reservation is
         * payload, even when it belongs to a third inactive root. */
        for (size_t j=0;j<VMP_NR;++j) {
            const struct pt64_vm_arena *a=&roots[j].arena;
            if (a->pages && p.phys>=a->base && p.phys<a->end) return EINVAL;
        }
        list[n++]=p;
    }
    if (!n) return OK;
    status=vm_pt64_replace_user_pages(&dst_vmp->vm_pt.pt_tree,list,n,&space);
    if (status==VM_PT64_OK) return OK;
    return status==VM_PT64_NOMEM ? ENOMEM : EFAULT;
}
