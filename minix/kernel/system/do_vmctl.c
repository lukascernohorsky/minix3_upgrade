/* The kernel call implemented in this file:
 *   m_type:	SYS_VMCTL
 *
 * The parameters for this kernel call are:
 *   	SVMCTL_WHO	which process
 *    	SVMCTL_PARAM	set this setting (VMCTL_*)
 *    	SVMCTL_VALUE	to this value
 */

#include "kernel/system.h"
#include "kernel/vm.h"
#include <assert.h>
#include <string.h>
#if defined(__x86_64__) && defined(__LP64__)
#include "native_boot_vm.h"
#endif

/*===========================================================================*
 *				do_vmctl				     *
 *===========================================================================*/
int do_vmctl(struct proc * caller, message * m_ptr)
{
  int proc_nr;
#if defined(__x86_64__) && defined(__LP64__)
  if (!caller || caller->p_nr != VM_PROC_NR) return EPERM;
  /* A completed exec receipt may outlive the current endpoint. Copy only
   * the exact scalar request from the trusted VM; never map a retired root. */
  if (m_ptr->SVMCTL_PARAM == VMCTL_AMD64_EXEC_RECEIPT) {
      struct pt64_exec_retirement_receipt_request request;
      if (caller != proc_addr(VM_PROC_NR) || m_ptr->SVMCTL_PTROOT ||
          m_ptr->m_vmctl_request.reserved || !m_ptr->SVMCTL_PTROOT_V ||
          m_ptr->SVMCTL_VALUE != sizeof(request)) return EPERM;
      int r=data_copy(VM_PROC_NR,(vir_bytes)m_ptr->SVMCTL_PTROOT_V,
          KERNEL,(vir_bytes)&request,sizeof(request));
      if (r!=OK) return r;
      return amd64_boot_exec_receipt(m_ptr->SVMCTL_WHO,&request);
  }
  /* A receipt refers to an already cleared endpoint. Never pass it
   * through the live endpoint lookup. The trusted VM provides a fixed
   * bounded inventory; the root value is a scalar, not a dereference. */
  if (m_ptr->SVMCTL_PARAM == VMCTL_AMD64_EXIT_RECEIPT) {
      static struct pt64_exit_retirement_request request;
      if (caller != proc_addr(VM_PROC_NR) || m_ptr->SVMCTL_PTROOT ||
          m_ptr->m_vmctl_request.reserved || !m_ptr->SVMCTL_PTROOT_V ||
          m_ptr->SVMCTL_VALUE != sizeof(request)) return EPERM;
      int r=data_copy(VM_PROC_NR,(vir_bytes)m_ptr->SVMCTL_PTROOT_V,
          KERNEL,(vir_bytes)&request,sizeof(request));
      if (r==OK) r=amd64_boot_exit_receipt(m_ptr->SVMCTL_WHO,&request);
      memset(&request,0,sizeof(request));
      return r;
  }
#endif
  endpoint_t ep = m_ptr->SVMCTL_WHO;
  struct proc *p, *rp, **rpp, *target;

  if(ep == SELF) { ep = caller->p_endpoint; }

  if(!isokendpt(ep, &proc_nr)) {
	printf("do_vmctl: unexpected endpoint %d from VM\n", ep);
	return EINVAL;
  }

  p = proc_addr(proc_nr);

  switch(m_ptr->SVMCTL_PARAM) {
	case VMCTL_CLEAR_PAGEFAULT:
#if defined(__x86_64__) && defined(__LP64__)
        if (caller!=proc_addr(VM_PROC_NR) || m_ptr->SVMCTL_PTROOT ||
            m_ptr->SVMCTL_PTROOT_V || m_ptr->m_vmctl_request.reserved) return EINVAL;
        return amd64_boot_complete_pagefault(p,m_ptr->SVMCTL_VALUE);
#else
		assert(RTS_ISSET(p,RTS_PAGEFAULT));
		RTS_UNSET(p, RTS_PAGEFAULT);
		return OK;
#endif
	case VMCTL_MEMREQ_GET:
		/* Send VM the information about the memory request. We can
		 * not simply send the first request on the list, because IPC
		 * filters may forbid VM from getting requests for particular
		 * sources. However, IPC filters are used only in rare cases.
		 */
		for (rpp = &vmrequest; *rpp != NULL;) {
			rp = *rpp;

			assert(RTS_ISSET(rp, RTS_VMREQUEST));
			assert(rp->p_vmrequest.vmresult != VMSUSPEND);

			/* The target can exit before VM drains this queue. Never
			 * pass a retired endpoint (or its reused slot) to VM.
			 * Remove the request before waking its live requester. */
			if (!isokendpt(rp->p_vmrequest.target, &proc_nr) ||
			    RTS_ISSET(proc_addr(proc_nr), RTS_NO_ENDPOINT)) {
				*rpp = rp->p_vmrequest.nextrequestor;
				rp->p_vmrequest.nextrequestor = NULL;
				rp->p_vmrequest.vmresult = EFAULT;
				if (rp->p_vmrequest.type == VMSTYPE_KERNELCALL)
					rp->p_misc_flags |= MF_KCALL_RESUME;
				else if (rp->p_vmrequest.type != VMSTYPE_MAP)
					panic("unexpected retired VM request target");
				RTS_UNSET(rp, RTS_VMREQUEST);
				continue;
			}
			target = proc_addr(proc_nr);

			/* Check against IPC filters. */
			if (!allow_ipc_filtered_memreq(rp, target)) {
				rpp = &rp->p_vmrequest.nextrequestor;
				continue;
			}

			/* Reply with request fields. */
			if (rp->p_vmrequest.req_type != VMPTYPE_CHECK)
				panic("VMREQUEST wrong type");

#if MINIX_IPC_CONFIG_NATIVE_AMD64
			minix_vmctl_pack_check(&m_ptr->m_vmctl_memreq,
				rp->p_vmrequest.target,
				rp->p_vmrequest.params.check.start,
				rp->p_vmrequest.params.check.length,
				rp->p_vmrequest.params.check.writeflag,
				rp->p_endpoint, NONE);
#else
			m_ptr->SVMCTL_MRG_TARGET	=
				rp->p_vmrequest.target;
			m_ptr->SVMCTL_MRG_ADDR		=
				rp->p_vmrequest.params.check.start;
			m_ptr->SVMCTL_MRG_LENGTH	=
				rp->p_vmrequest.params.check.length;
			m_ptr->SVMCTL_MRG_FLAG		=
				rp->p_vmrequest.params.check.writeflag;
			m_ptr->SVMCTL_MRG_REQUESTOR = (void *) rp->p_endpoint;
#endif

			rp->p_vmrequest.vmresult = VMSUSPEND;

			/* Remove from request chain. */
			*rpp = rp->p_vmrequest.nextrequestor;
			rp->p_vmrequest.nextrequestor = NULL;

			return rp->p_vmrequest.req_type;
		}

		return ENOENT;

	case VMCTL_MEMREQ_REPLY:
		/* Do not accept a reply to an unsent or already finished
		 * operation. A rejected reply leaves the request unchanged. */
		if (!RTS_ISSET(p, RTS_VMREQUEST) ||
		    p->p_vmrequest.vmresult != VMSUSPEND ||
		    m_ptr->SVMCTL_VALUE == VMSUSPEND)
			return EINVAL;
        /* A normal asynchronous file read can complete after its target
         * exits. The requesting process is still identified by its exact
         * live endpoint above. Never report success for a retired target
         * or derive a pointer to a replacement in that slot. */
        target = NULL;
        if (isokendpt(p->p_vmrequest.target, &proc_nr) &&
            !RTS_ISSET(proc_addr(proc_nr), RTS_NO_ENDPOINT))
            target = proc_addr(proc_nr);
        p->p_vmrequest.vmresult = target ? m_ptr->SVMCTL_VALUE : EFAULT;
        assert(p->p_vmrequest.vmresult != VMSUSPEND);

		switch(p->p_vmrequest.type) {
		case VMSTYPE_KERNELCALL:
			/*
			 * we will have to resume execution of the kernel call
			 * as soon the scheduler picks up this process again
			 */
			p->p_misc_flags |= MF_KCALL_RESUME;
			break;
		case VMSTYPE_DELIVERMSG:
			assert(p->p_misc_flags & MF_DELIVERMSG);
			assert(p == target);
			assert(RTS_ISSET(p, RTS_VMREQUEST));
			break;
		case VMSTYPE_MAP:
			assert(RTS_ISSET(p, RTS_VMREQUEST));
			break;
		default:
			panic("strange request type: %d",p->p_vmrequest.type);
		}

		RTS_UNSET(p, RTS_VMREQUEST);
		return OK;

	case VMCTL_KERN_PHYSMAP:
	{
		int i = m_ptr->SVMCTL_VALUE;
		return arch_phys_map(i,
			(phys_bytes *) &m_ptr->SVMCTL_MAP_PHYS_ADDR,
			(phys_bytes *) &m_ptr->SVMCTL_MAP_PHYS_LEN,
			&m_ptr->SVMCTL_MAP_FLAGS);
	}
	case VMCTL_KERN_MAP_REPLY:
	{
		return arch_phys_map_reply(m_ptr->SVMCTL_VALUE,
			(vir_bytes) m_ptr->SVMCTL_MAP_VIR_ADDR);
	}
	case VMCTL_VMINHIBIT_SET:
		/* check if we must stop a process on a different CPU */
#if CONFIG_SMP
		if (p->p_cpu != cpuid) {
			smp_schedule_vminhibit(p);
		} else
#endif
			RTS_SET(p, RTS_VMINHIBIT);
#if CONFIG_SMP
		p->p_misc_flags |= MF_FLUSH_TLB;
#endif
		return OK;
	case VMCTL_VMINHIBIT_CLEAR:
#if defined(__x86_64__) && defined(__LP64__)
        return ENOTSUP; /* active native TLB and scheduling ownership pending */
#else
		assert(RTS_ISSET(p, RTS_VMINHIBIT));
		/*
		 * the processes is certainly not runnable, no need to tell its
		 * cpu
		 */
		RTS_UNSET(p, RTS_VMINHIBIT);
#ifdef CONFIG_SMP
		if (p->p_misc_flags & MF_SENDA_VM_MISS) {
			struct priv *privp;
			p->p_misc_flags &= ~MF_SENDA_VM_MISS;
			privp = priv(p);
			try_deliver_senda(p, (asynmsg_t *) privp->s_asyntab,
							privp->s_asynsize);
		}
		/*
		 * We don't know whether kernel has the changed mapping
		 * installed to access userspace memory. And if so, on what CPU.
		 * More over we don't know what mapping has changed and how and
		 * therefore we must invalidate all mappings we have anywhere.
		 * Next time we map memory, we map it fresh.
		 */
		bits_fill(p->p_stale_tlb, CONFIG_MAX_CPUS);
#endif
		return OK;
#endif
	case VMCTL_CLEARMAPCACHE:
#if defined(__x86_64__) && defined(__LP64__)
        return arch_do_vmctl(m_ptr,p); /* native UP current-root flush */
#else
		/* VM says: forget about old mappings we have cached. */
		mem_clear_mapcache();
		return OK;
#endif
	case VMCTL_BOOTINHIBIT_CLEAR:
#if defined(__x86_64__) && defined(__LP64__)
        return arch_do_vmctl(m_ptr,p);
#else
		RTS_UNSET(p, RTS_BOOTINHIBIT);
		return OK;
#endif
  }

  /* Try architecture-specific vmctls. */
  return arch_do_vmctl(m_ptr, p);
}
