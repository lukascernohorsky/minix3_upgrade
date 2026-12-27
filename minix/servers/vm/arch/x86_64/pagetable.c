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
    if (pt!=&vmproc[VM_PROC_NR].vm_pt || pt->state!=PT64_VM_KERNEL_OWNED)
        return EBUSY;
    for (;;) {
        message m={0};
        m.SVMCTL_WHO=SELF;
        m.SVMCTL_PARAM=VMCTL_AMD64_CHECK_PAGE;
        m.SVMCTL_PTROOT=pt->pt_tree.root.phys;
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
    message m={0};
    m.SVMCTL_WHO=SELF;
    m.SVMCTL_PARAM=param;
    m.SVMCTL_PTROOT_V=(void *)va;
    m.SVMCTL_PTROOT=pa;
    m.SVMCTL_VALUE=pages;
    return _kernel_call(SYS_VMCTL,&m);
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

void
vm_freepages(vir_bytes va, int pages)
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
    free_mem(pa/VM_PAGE_SIZE,pages);
}

int
get_vm_self_pages(void)
{
    return self_pages;
}
