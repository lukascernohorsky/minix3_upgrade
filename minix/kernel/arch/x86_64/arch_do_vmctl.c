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
    case VMCTL_AMD64_FORK_COMMIT: {
        static struct pt64_fork_bind request;
        if (m_ptr->SVMCTL_VALUE!=sizeof(request)) return EINVAL;
        int r=data_copy(VM_PROC_NR,(vir_bytes)m_ptr->SVMCTL_PTROOT_V,
            KERNEL,(vir_bytes)&request,sizeof(request));
        if (r!=OK) return r;
        endpoint_t child;
        vir_bytes mail;
        r=amd64_boot_commit_fork(p,&request,&child,&mail);
        if (r==OK) {
            m_ptr->SVMCTL_WHO=child;
            m_ptr->SVMCTL_PTROOT_V=(void *)mail;
        }
        return r;
    }
    case VMCTL_AMD64_EXEC_DETACH:
        if (m_ptr->SVMCTL_VALUE!=1) return EINVAL;
        return amd64_boot_exec_detach(p,(vir_bytes)m_ptr->SVMCTL_PTROOT_V,
            m_ptr->SVMCTL_PTROOT);
    case VMCTL_AMD64_EXEC_COMMIT: {
        static struct pt64_exec_bind request;
        if (m_ptr->SVMCTL_VALUE!=sizeof(request)) return EINVAL;
        int r=data_copy(VM_PROC_NR,(vir_bytes)m_ptr->SVMCTL_PTROOT_V,
            KERNEL,(vir_bytes)&request,sizeof(request));
        if (r!=OK) return r;
        return amd64_boot_commit_exec(p,&request);
    }
    case VMCTL_AMD64_EXEC_ABORT:
        if (!amd64_boot_exec_authorized(p,0) || m_ptr->SVMCTL_VALUE!=0)
            return EPERM;
        amd64_boot_exec_reset();
        return OK;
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
    case VMCTL_AMD64_MAP_BOOT_ANON:
    case VMCTL_AMD64_UNMAP_BOOT_ANON:
        return amd64_boot_service_anon_map(p,(uintptr_t)m_ptr->SVMCTL_PTROOT_V,
            m_ptr->SVMCTL_PTROOT,m_ptr->SVMCTL_VALUE,
            m_ptr->SVMCTL_PARAM==VMCTL_AMD64_UNMAP_BOOT_ANON);
    case VMCTL_AMD64_MAP_USER_ANON:
    case VMCTL_AMD64_UNMAP_USER_ANON:
        return amd64_boot_user_anon_map(p,(uintptr_t)m_ptr->SVMCTL_PTROOT_V,
            m_ptr->SVMCTL_PTROOT,m_ptr->SVMCTL_VALUE,
            m_ptr->SVMCTL_PARAM==VMCTL_AMD64_UNMAP_USER_ANON);
    case VMCTL_AMD64_PIN_MFS_CACHE:
        if (m_ptr->SVMCTL_VALUE!=0 || m_ptr->m_vmctl_request.reserved)
            return EINVAL;
        return amd64_boot_mfs_cache_pin(p,(uintptr_t)m_ptr->SVMCTL_PTROOT_V,
            m_ptr->SVMCTL_PTROOT);
    case VMCTL_AMD64_UNPIN_MFS_CACHE:
        if (m_ptr->SVMCTL_VALUE!=0 || m_ptr->SVMCTL_PTROOT_V ||
            m_ptr->m_vmctl_request.reserved) return EINVAL;
        return amd64_boot_mfs_cache_unpin(p,m_ptr->SVMCTL_PTROOT);
    case VMCTL_AMD64_MAP_MFS_CACHE:
        if (m_ptr->m_vmctl_request.reserved) return EINVAL;
        return amd64_boot_mfs_cache_map(p,(uintptr_t)m_ptr->SVMCTL_PTROOT_V,
            m_ptr->SVMCTL_PTROOT,m_ptr->SVMCTL_VALUE);
    case VMCTL_AMD64_REATTACH_MFS_CACHE:
        if (m_ptr->m_vmctl_request.reserved || m_ptr->SVMCTL_VALUE!=1) return EINVAL;
        return amd64_boot_mfs_cache_reattach(p,(uintptr_t)m_ptr->SVMCTL_PTROOT_V,
            m_ptr->SVMCTL_PTROOT,m_ptr->SVMCTL_VALUE);
    case VMCTL_AMD64_COW_USER_CACHE:
        if (m_ptr->m_vmctl_request.reserved || m_ptr->SVMCTL_VALUE<=0)
            return EINVAL;
        return amd64_boot_user_cache_cow(p,(uintptr_t)m_ptr->SVMCTL_PTROOT_V,
            m_ptr->SVMCTL_PTROOT,(uint64_t)m_ptr->SVMCTL_VALUE);
    case VMCTL_AMD64_MAP_USER_CACHE:
    case VMCTL_AMD64_VERIFY_USER_CACHE:
        if (m_ptr->SVMCTL_VALUE!=1 || m_ptr->m_vmctl_request.reserved)
            return EINVAL;
        return amd64_boot_user_cache_map(p,(uintptr_t)m_ptr->SVMCTL_PTROOT_V,
            m_ptr->SVMCTL_PTROOT,m_ptr->SVMCTL_PARAM==VMCTL_AMD64_VERIFY_USER_CACHE);
    case VMCTL_AMD64_CHECK_PAGE: {
        vir_bytes va=(vir_bytes)m_ptr->SVMCTL_PTROOT_V;
        phys_bytes pa;
        uint64_t entry;
        /* do_vmctl admits only the VM service. Check the actual pinned
         * root identity, not a caller-supplied page-table pointer. */
        if (!amd64_boot_kernel_active() ||
            get_cpulocal_var(proc_ptr)!=proc_addr(VM_PROC_NR) ||
            !amd64_boot_root_ready(p) || !p->p_seg.p_cr3 ||
            m_ptr->SVMCTL_PTROOT!=p->p_seg.p_cr3 ||
            (va&(AMD64_BOOTSTRAP_PAGE_SIZE-1)) ||
            (m_ptr->SVMCTL_VALUE!=0 && m_ptr->SVMCTL_VALUE!=1))
            return EINVAL;
        int r=vm_lookup(p,va,&pa,&entry);
        if (r!=OK) r=EFAULT;
        else if (m_ptr->SVMCTL_VALUE && !(entry&AMD64_BOOTSTRAP_PTE_WRITE))
            r=EACCES;
#ifdef MINIX_AMD64_REAL_TTY_IRQ_CHECK
        extern void amd64_test_vm_root_check(struct proc *, int, int);
        amd64_test_vm_root_check(p,m_ptr->SVMCTL_VALUE,r);
#endif
        return r;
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
        /* The native bootstrap captures every VM trap in the pinned
         * kernel root. The current ptproc/CR3 pair is therefore not a
         * live VM root, as expected by the legacy flush request. For
         * the admitted initial VM's own root, make a real checked
         * round trip via the existing non-PCID CR3 transition and
         * restore the supervisor root before returning. Do not select
         * a caller-supplied root or claim a remote/SMP flush. */
        if (amd64_boot_kernel_active() && p==proc_addr(VM_PROC_NR) &&
            get_cpulocal_var(proc_ptr)==p) {
            if (m_ptr->SVMCTL_VALUE!=0 || !amd64_boot_copy_ready(p))
                return EINVAL;
            int r=amd64_boot_switch_copy(p,1);
            if (r!=OK) return r;
            if (amd64_boot_switch_copy(p,0)!=OK ||
                !amd64_boot_kernel_active())
                panic("native VM TLB flush root restore");
#ifdef MINIX_AMD64_VM_BOOT_TEST
            extern void amd64_test_vm_self_flush(void);
            amd64_test_vm_self_flush();
#endif
            return OK;
        }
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
