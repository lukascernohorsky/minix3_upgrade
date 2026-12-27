#include "kernel/system.h"
#include "native_boot_vm.h"
#include "bootstrap_paging.h"

/* Native VMCTL translation. A VM-private virtual pointer is not a
 * trusted kernel table alias. Initial admission is kernel-owned and
 * leaves processes inhibited until the native dispatcher is ready. */
int
arch_do_vmctl(message *m_ptr, struct proc *p)
{
    if (!m_ptr || !p || !proc_ptr_ok(p) || isemptyp(p)) return EINVAL;
    switch (m_ptr->SVMCTL_PARAM) {
    case VMCTL_AMD64_BIND_BOOT: {
        static struct pt64_boot_bind request;
        if (m_ptr->SVMCTL_VALUE!=sizeof(request)) return EINVAL;
        int r=data_copy(VM_PROC_NR,(vir_bytes)m_ptr->SVMCTL_PTROOT_V,
            KERNEL,(vir_bytes)&request,sizeof(request));
        if (r!=OK) return r;
        return amd64_boot_bind_service(p,&request);
    }
    case VMCTL_BOOTINHIBIT_CLEAR:
        if (!amd64_boot_service_ready(p)) return ENOTSUP;
        RTS_UNSET(p,RTS_BOOTINHIBIT|RTS_VMINHIBIT);
        return OK;
    case VMCTL_GET_PDBR:
        if (p->p_seg.p_cr3 & ~AMD64_BOOTSTRAP_PTE_ADDR) return EFAULT;
        m_ptr->SVMCTL_PDBR=p->p_seg.p_cr3;
        return OK;
    case VMCTL_AMD64_MAP_SELF:
    case VMCTL_AMD64_UNMAP_SELF:
        return amd64_boot_vm_self_map(p,(uintptr_t)m_ptr->SVMCTL_PTROOT_V,
            m_ptr->SVMCTL_PTROOT,m_ptr->SVMCTL_VALUE,
            m_ptr->SVMCTL_PARAM==VMCTL_AMD64_UNMAP_SELF);
    case VMCTL_AMD64_CHECK_PAGE: {
        vir_bytes va=(vir_bytes)m_ptr->SVMCTL_PTROOT_V;
        phys_bytes pa;
        uint64_t entry;
        if (p->p_nr!=VM_PROC_NR || !p->p_seg.p_cr3 ||
            m_ptr->SVMCTL_PTROOT!=p->p_seg.p_cr3 ||
            (va&(AMD64_BOOTSTRAP_PAGE_SIZE-1)) ||
            (m_ptr->SVMCTL_VALUE!=0 && m_ptr->SVMCTL_VALUE!=1))
            return EINVAL;
        if (vm_lookup(p,va,&pa,&entry)!=OK) return EFAULT;
        if (m_ptr->SVMCTL_VALUE && !(entry&AMD64_BOOTSTRAP_PTE_WRITE))
            return EACCES;
        return OK;
    }
    case VMCTL_SETADDRSPACE:
        /* No verified transfer from the running VM's private alias yet. */
        return ENOTSUP;
    case VMCTL_CLEARMAPCACHE:
        /* Native copies walk the owned root, not legacy temporary PTEs.
         * On UP invalidate the running VM root; other roots and SMP
         * still require the existing ownership/synchronization gates. */
        if (p->p_nr!=VM_PROC_NR || m_ptr->SVMCTL_VALUE!=0) return EINVAL;
        /* FALLTHROUGH */
    case VMCTL_FLUSHTLB: {
        struct amd64_native_cr3_request req;
        int status=amd64_kernel_vm_flush_request(p,get_cpulocal_var(ptproc),&req);
        if (status!=OK) return status;
        switch (minix_amd64_cr3_switch(&req)) {
        case AMD64_NATIVE_CR3_OK: return OK;
        case AMD64_NATIVE_CR3_STALE: return EAGAIN;
        case AMD64_NATIVE_CR3_MODE: return EBUSY;
        default: return EFAULT;
        }
    }
    case VMCTL_I386_INVLPG:
        /* The legacy SVMCTL_VALUE cannot convey a native virtual address. */
        return ENOTSUP;
    default: return EINVAL;
    }
}
