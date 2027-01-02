
#define _SYSTEM 1

#include <minix/callnr.h>
#include <minix/com.h>
#include <minix/config.h>
#include <minix/const.h>
#include <minix/ds.h>
#include <minix/endpoint.h>
#include <minix/minlib.h>
#include <minix/type.h>
#include <minix/ipc.h>
#include <minix/sysutil.h>
#include <minix/syslib.h>
#include <minix/safecopies.h>
#include <minix/bitmap.h>
#include <minix/vfsif.h>

#include <machine/vmparam.h>

#include <errno.h>
#include <string.h>
#include <stdio.h>
#include <fcntl.h>
#include <signal.h>
#include <assert.h>
#include <stdint.h>

#include "glo.h"
#include "proto.h"
#include "util.h"
#include "region.h"
#include "checked_range.h"

/* Only scalar identity is retained across a VFS callback. The region
 * may be unmapped, split or replaced while an I/O is outstanding. The
 * original VM descriptor stays valid until the FIFO has serviced FDIO. */
struct pending_file_page {
	u64_t offset;
	u32_t region_id;
	int fd;
};

struct pf_state {
        endpoint_t ep;
        vir_bytes vaddr;
	u32_t err;
	struct pending_file_page file;
};

struct hm_state {
	endpoint_t caller;	/* KERNEL or process? if NONE, no callback */
	endpoint_t requestor;	/* on behalf of whom? */
	int transid;		/* VFS transaction id if valid */
	endpoint_t target;	/* full endpoint of target address space */
	vir_bytes mem, len;	/* memory range */
	int wrflag;		/* must it be writable or not */
	int valid;		/* sanity check */
	int vfs_avail;		/* may vfs be called to satisfy this range? */
	struct pending_file_page file;
#define VALID	0xc0ff1
};

/* The minimum VFS queue callback allocation is 70 bytes. */
_Static_assert(sizeof(struct pf_state) <= 70, "page fault callback state");
_Static_assert(sizeof(struct hm_state) <= 70, "memory check callback state");

static void handle_memory_continue(struct vmproc *vmp, message *m,
        void *arg, void *statearg);
static int handle_memory_step(struct hm_state *hmstate, int retry);
static void handle_memory_final(struct hm_state *state, int result);

/*===========================================================================*
 *				pf_errstr	     		     	*
 *===========================================================================*/
char *pf_errstr(u32_t err)
{
	static char buf[100];

	snprintf(buf, sizeof(buf), "err 0x%lx ", (long)err);
	if(PFERR_NOPAGE(err)) strcat(buf, "nopage ");
	if(PFERR_PROT(err)) strcat(buf, "protection ");
	if(PFERR_WRITE(err)) strcat(buf, "write");
	if(PFERR_READ(err)) strcat(buf, "read");

	return buf;
}

/* Capture the backing of the exact virtual byte within a file region.
 * The non-reused region ID distinguishes an unmap/remap even if the
 * same file, descriptor and virtual address are used again. */
static struct pending_file_page file_page_identity(struct vir_region *vr,
    vir_bytes addr)
{
	struct pending_file_page id = {0};
	if (vr && vr->id && vr->def_memtype == &mem_type_mappedfile &&
	    vr->param.file.inited && vr->param.file.fdref &&
	    addr >= vr->vaddr && addr - vr->vaddr < vr->length &&
	    addr - vr->vaddr <= UINT64_MAX - vr->param.file.offset) {
		id.region_id = vr->id;
		id.offset = vr->param.file.offset + (addr - vr->vaddr);
		id.fd = vr->param.file.fdref->fd;
	}
	return id;
}

static int file_page_matches(struct vmproc *vmp, vir_bytes addr, int write,
    const struct pending_file_page *expected)
{
	struct vir_region *vr = map_lookup(vmp, addr, NULL);
	struct pending_file_page current = file_page_identity(vr, addr);
	return expected->region_id && current.region_id == expected->region_id &&
	    current.fd == expected->fd && current.offset == expected->offset &&
	    (!write || (vr->flags & VR_WRITABLE));
}

/* Only the original, still-current region can lose its empty placeholder.
 * The callback retains no region or block pointer across the I/O. */
static void discard_failed_file_page(struct vmproc *vmp, vir_bytes addr,
    int write, const struct pending_file_page *expected)
{
	struct vir_region *vr;

	if (!file_page_matches(vmp, addr, write, expected))
		return;
	vr = map_lookup(vmp, addr, NULL);
	map_discard_file_placeholder(vr, addr - vr->vaddr);
}

static void pf_cont(struct vmproc *vmp, message *m, void *arg, void *statearg);

static void handle_memory_continue(struct vmproc *vmp, message *m, void *arg, void *statearg);

/* Only terminate a live fault using the existing PM signal and kernel
 * fault completion protocol. A failed file read may not retry as success. */
static void pagefault_failed(endpoint_t ep)
{
    int r;
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    /* Native VM can complete only the recorded hardware fault; the
     * kernel queues the corresponding signal to the existing PM. */
    if ((r=sys_vmctl(ep, VMCTL_CLEAR_PAGEFAULT, EFAULT)) != OK)
        panic("do_pagefaults: native failure completion: %d", r);
#else
    if ((r=sys_kill(ep, SIGSEGV)) != OK)
        panic("sys_kill failed: %d", r);
    if ((r=sys_vmctl(ep, VMCTL_CLEAR_PAGEFAULT, 0)) != OK)
        panic("do_pagefaults: sys_vmctl failed: %d", ep);
#endif
}

static void handle_pagefault(endpoint_t ep, vir_bytes addr, u32_t err, int retry)
{
	struct vmproc *vmp;
	int s, result;
	struct vir_region *region;
	vir_bytes offset;
	int p, wr = PFERR_WRITE(err);
	int io = 0;

	if(vm_isokendpt(ep, &p) != OK)
		panic("handle_pagefault: endpoint wrong: %d", ep);

	vmp = &vmproc[p];
	assert(vmp->vm_flags & VMF_INUSE);

	/* See if address is valid at all. */
	if(!(region = map_lookup(vmp, addr, NULL))) {
		if(PFERR_PROT(err))  {
			printf("VM: pagefault: SIGSEGV %d protected addr 0x%lx; %s\n",
				ep, addr, pf_errstr(err));
		} else {
			assert(PFERR_NOPAGE(err));
			printf("VM: pagefault: SIGSEGV %d bad addr 0x%lx; %s\n",
					ep, addr, pf_errstr(err));
			sys_diagctl_stacktrace(ep);
		}
		pagefault_failed(ep);
		return;
	}

	/* If process was writing, see if it's writable. */
	if(!(region->flags & VR_WRITABLE) && wr) {
		printf("VM: pagefault: SIGSEGV %d ro map 0x%lx %s\n",
				ep, addr, pf_errstr(err));
		pagefault_failed(ep);
		return;
	}

	assert(addr >= region->vaddr);
	offset = addr - region->vaddr;

	/* Access is allowed; handle it. */
	if(retry) {
		result = map_pf(vmp, region, offset, wr, NULL, NULL, 0, &io);
		assert(result != SUSPEND);
	} else {
		struct pf_state state;
		state.ep = ep;
		state.vaddr = addr;
		state.err = err;
		state.file = file_page_identity(region, addr);
		result = map_pf(vmp, region, offset, wr, pf_cont,
			&state, sizeof(state), &io);
	}
	if (io)
		vmp->vm_major_page_fault++;
	else
		vmp->vm_minor_page_fault++;

	if(result == SUSPEND) {
		return;
	}

	if(result != OK) {
		printf("VM: pagefault: SIGSEGV %d pagefault not handled\n", ep);
		pagefault_failed(ep);
		return;
	}

        pt_clearmapcache();

	/* Pagefault is handled, so now reactivate the process. */
	s=sys_vmctl(ep, VMCTL_CLEAR_PAGEFAULT, 0);
#if MINIX_IPC_CONFIG_NATIVE_AMD64
	if (s==EFAULT) { pagefault_failed(ep); return; }
#endif
	if (s!=OK) panic("do_pagefaults: sys_vmctl failed: %d", ep);
}


static void pf_cont(struct vmproc *vmp, message *m,
        void *arg, void *statearg)
{
	struct pf_state *state = statearg;
	int p;
	if (!vmp || vm_isokendpt(state->ep, &p) != OK ||
	    vmp != &vmproc[p] || (vmp->vm_flags & VMF_EXITING)) return;
	if (m->VMV_RESULT != OK) {
		discard_failed_file_page(vmp, state->vaddr,
		    PFERR_WRITE(state->err), &state->file);
		printf("VM: pagefault: file I/O failed for %d\n", state->ep);
		pagefault_failed(state->ep);
		return;
	}
	if (!file_page_matches(vmp, state->vaddr, PFERR_WRITE(state->err),
	    &state->file)) {
		pagefault_failed(state->ep);
		return;
	}
	handle_pagefault(state->ep, state->vaddr, state->err, 1);
}

static void handle_memory_continue(struct vmproc *vmp, message *m,
        void *arg, void *statearg)
{
	int r;
	struct hm_state *state = statearg;
	assert(state);
	assert(state->caller != NONE);
	assert(state->valid == VALID);

	/* VFS may finish a normal read after the target begins exit. Never
	 * follow a slot pointer across asynchronous I/O. Complete a live
	 * requesting operation with the normal error instead. */
	int p;
	if (state->caller == KERNEL) {
		if (vm_isokendpt(state->requestor, &p) != OK) return;
		if (vmproc[p].vm_flags & VMF_EXITING) {
			handle_memory_final(state, EFAULT);
			return;
		}
	}
	if (!vmp || vm_isokendpt(state->target, &p) != OK ||
	    vmp != &vmproc[p] || (vmp->vm_flags & VMF_EXITING)) {
		handle_memory_final(state, EFAULT);
		return;
	}
	if(m->VMV_RESULT != OK) {
		discard_failed_file_page(vmp, state->mem, state->wrflag,
		    &state->file);
		printf("VM: handle_memory_continue: vfs request failed\n");
		handle_memory_final(state, m->VMV_RESULT);
		return;
	}

	if (!file_page_matches(vmp, state->mem, state->wrflag, &state->file)) {
		handle_memory_final(state, EFAULT);
		return;
	}
	r = handle_memory_step(state, TRUE /*retry*/);

	assert(state->valid == VALID);

	if(r == SUSPEND) {
		return;
	}

	assert(state->valid == VALID);

	handle_memory_final(state, r);
}

static void handle_memory_final(struct hm_state *state, int result)
{
	int r, flag;

	assert(state);
	assert(state->valid == VALID);

	if(state->caller == KERNEL) {
		int p;
		/* The exact requestor may have exited while VFS was busy. A
		 * successor in the same slot must never receive this reply. */
		if (vm_isokendpt(state->requestor, &p) != OK) return;
		if((r=sys_vmctl(state->requestor, VMCTL_MEMREQ_REPLY, result)) != OK)
			panic("handle_memory_continue: sys_vmctl failed: %d", r);
	} else if(state->caller != NONE) {
		/* Send a reply msg */
		message msg;
		memset(&msg, 0, sizeof(msg));
		msg.m_type = result;

		if(IS_VFS_FS_TRANSID(state->transid)) {
			assert(state->caller == VFS_PROC_NR);
			/* If a transaction ID was set, reset it */
			msg.m_type = TRNS_ADD_ID(msg.m_type, state->transid);
			flag = AMF_NOREPLY;
		} else
			flag = 0;

		/*
		 * Use AMF_NOREPLY only if there was a transaction ID, which
		 * signifies that VFS issued the request asynchronously.
		 */
		if(asynsend3(state->caller, &msg, flag) != OK) {
			panic("handle_memory_final: asynsend3 failed");
		}

		assert(state->valid == VALID);

		/* fail fast if anyone tries to access this state again */
		memset(state, 0, sizeof(*state));
	}
}

/*===========================================================================*
 *				do_pagefaults	     		     *
 *===========================================================================*/
void do_pagefaults(message *m)
{
	int slot;
	if (vm_isokendpt(m->m_source,&slot)!=OK ||
	    (vmproc[slot].vm_flags&VMF_EXITING)) return;
	handle_pagefault(m->m_source, m->VPF_ADDR, m->VPF_FLAGS, 0);
}

int handle_memory_once(struct vmproc *vmp, vir_bytes mem, vir_bytes len,
	int wrflag)
{
	int r;
	r = handle_memory_start(vmp, mem, len, wrflag, NONE, NONE, 0, 0);
	assert(r != SUSPEND);
	return r;
}

int handle_memory_start(struct vmproc *vmp, vir_bytes mem, vir_bytes len,
	int wrflag, endpoint_t caller, endpoint_t requestor, int transid,
	int vfs_avail)
{
	int r;
	struct hm_state state;
	uint64_t aligned, rounded;

	state.target = vmp->vm_endpoint;
	state.mem = mem;
	state.len = len;
	state.wrflag = wrflag;
	state.requestor = requestor;
	state.caller = caller;
	state.transid = transid;
	state.valid = VALID;
	state.vfs_avail = vfs_avail;
	state.file = (struct pending_file_page){0};

	/* An empty memory operation touches no pages. Align nonempty
	 * ranges without truncation on either supported address width. */
	if (!len) r = OK;
	else if (!vm_checked_page_range(mem, len, VM_PAGE_SIZE,
	    (vir_bytes)-1, &aligned, &rounded)) r = EFAULT;
	else {
		state.mem = (vir_bytes)aligned;
		state.len = (vir_bytes)rounded;
		r = handle_memory_step(&state, FALSE /*retry*/);
	}

	if(r == SUSPEND) {
		assert(caller != NONE);
		assert(vfs_avail);
	} else {
		handle_memory_final(&state, r);
	}

	return r;
}

/*===========================================================================*
 *				   do_memory	     			     *
 *===========================================================================*/
void do_memory(void)
{
	endpoint_t who, who_s, requestor;
	vir_bytes mem, mem_s;
	vir_bytes len;
	int wrflag;

	while(1) {
		int p, r = OK;
		struct vmproc *vmp;

		r = sys_vmctl_get_memreq(&who, &mem, &len, &wrflag, &who_s,
			&mem_s, &requestor);

		switch(r) {
		case VMPTYPE_CHECK:
		{
			int transid = 0;
			int vfs_avail, reqslot;

			if (vm_isokendpt(requestor, &reqslot) != OK)
				break;
			/* The kernel may have delivered the request just before
			 * the target retired in VM. Complete the live requester
			 * with an ordinary error, rather than following its slot
			 * or aborting the VM service. */
			if ((vmproc[reqslot].vm_flags & VMF_EXITING) ||
			    vm_isokendpt(who, &p) != OK ||
			    (vmproc[p].vm_flags & VMF_EXITING)) {
				struct hm_state state = {
					.caller = KERNEL,
					.requestor = requestor,
					.target = who,
					.valid = VALID
				};
				handle_memory_final(&state, EFAULT);
				break;
			}
			vmp = &vmproc[p];

			assert(!IS_VFS_FS_TRANSID(transid));

			/* is VFS blocked? */
			if(requestor == VFS_PROC_NR) vfs_avail = 0;
			else vfs_avail = 1;

			handle_memory_start(vmp, mem, len, wrflag,
				KERNEL, requestor, transid, vfs_avail);

			break;
		}

		default:
			return;
		}
	}
}

static int handle_memory_step(struct hm_state *hmstate, int retry)
{
	struct vir_region *region;
	struct vmproc *vmp;
	vir_bytes offset, length, sublen;
	int r, p;

	/* Page-align memory and length. */
	assert(hmstate);
	assert(hmstate->valid == VALID);
	assert(!(hmstate->mem % VM_PAGE_SIZE));
	assert(!(hmstate->len % VM_PAGE_SIZE));
	if (vm_isokendpt(hmstate->target, &p) != OK) return EFAULT;
	vmp = &vmproc[p];
	if (vmp->vm_flags & VMF_EXITING) return EFAULT;

	while(hmstate->len > 0) {
		if(!(region = map_lookup(vmp, hmstate->mem, NULL))) {
#if VERBOSE
			map_printmap(vmp);
			printf("VM: do_memory: memory doesn't exist\n");
#endif
			return EFAULT;
		} else if(!(region->flags & VR_WRITABLE) && hmstate->wrflag) {
#if VERBOSE
			printf("VM: do_memory: write to unwritable map\n");
#endif
			return EFAULT;
		}

		assert(region->vaddr <= hmstate->mem);
		assert(!(region->vaddr % VM_PAGE_SIZE));
		offset = hmstate->mem - region->vaddr;
		length = hmstate->len;
		if (length > region->length - offset)
			length = region->length - offset;

		/*
		 * Handle one page at a time.  While it seems beneficial to
		 * handle multiple pages in one go, the opposite is true:
		 * map_handle_memory will handle one page at a time anyway, and
		 * if we give it the whole range multiple times, it will have
		 * to recheck pages it already handled.  In addition, in order
		 * to handle one-shot pages, we need to know whether we are
		 * retrying a single page, and that is not possible if this is
		 * hidden in map_handle_memory.
		 */
		while (length > 0) {
			sublen = VM_PAGE_SIZE;

			assert(sublen <= length);
			assert(offset + sublen <= region->length);

			/*
			 * Upon the second try for this range, do not allow
			 * calling into VFS again.  This prevents eternal loops
			 * in case the FS messes up, and allows one-shot pages
			 * to be mapped in on the second call.
			 */
			if((region->def_memtype == &mem_type_mappedfile &&
			    (!hmstate->vfs_avail || retry)) ||
			    hmstate->caller == NONE) {
				r = map_handle_memory(vmp, region,
				    offset, sublen, hmstate->wrflag, NULL,
				    NULL, 0);
				assert(r != SUSPEND);
			} else {
				hmstate->file = file_page_identity(region, hmstate->mem);
				r = map_handle_memory(vmp, region,
				    offset, sublen, hmstate->wrflag,
				    handle_memory_continue, hmstate,
				    sizeof(*hmstate));
			}

			if(r != OK) return r;

			hmstate->len -= sublen;
			hmstate->mem += sublen;

			offset += sublen;
			length -= sublen;
			retry = FALSE;
		}
	}

	return OK;
}

