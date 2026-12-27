/* Initial kernel-owned VM root. Only the kernel has a supervisor alias
 * for these page tables. Never treat a physical root as a VM pointer. */
#define _SYSTEM 1
#include <minix/com.h>
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <errno.h>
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
