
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
#include <minix/bitmap.h>

#include <errno.h>
#include <assert.h>
#include <limits.h>

#include "glo.h"
#include "proto.h"
#include "util.h"
#include "sanitycheck.h"

static void reset_vm_rusage(struct vmproc *vmp)
{
	vmp->vm_total = 0;
	vmp->vm_total_max = 0;
	vmp->vm_minor_page_fault = 0;
	vmp->vm_major_page_fault = 0;
}

void free_proc(struct vmproc *vmp)
{
	/* Exit and exec teardown never recycle device-owned pages. */
	vm_dma_owner_lost(vmp->vm_endpoint);
	vm_page_owner_lost(vmp->vm_endpoint);
	map_free_proc(vmp);
	pt_free(&vmp->vm_pt);
	region_init(&vmp->vm_regions_avl);
#if VMSTATS
	vmp->vm_bytecopies = 0;
#endif
	vmp->vm_region_top = 0;
#if defined(__x86_64__) && defined(__LP64__)
	vmp->vm_boot_heap_floor = vmp->vm_boot_heap_limit = vmp->vm_boot_heap_brk = 0;
#endif
	reset_vm_rusage(vmp);
}

void clear_proc(struct vmproc *vmp)
{
	region_init(&vmp->vm_regions_avl);
	acl_clear(vmp);
	vmp->vm_flags = 0;		/* Clear INUSE, so slot is free. */
#if VMSTATS
	vmp->vm_bytecopies = 0;
#endif
	vmp->vm_region_top = 0;
#if defined(__x86_64__) && defined(__LP64__)
	vmp->vm_boot_heap_floor = vmp->vm_boot_heap_limit = vmp->vm_boot_heap_brk = 0;
#endif
	reset_vm_rusage(vmp);
}

/*===========================================================================*
 *				do_exit					     *
 *===========================================================================*/
int do_exit(message *msg)
{
	int proc;
	struct vmproc *vmp;

SANITYCHECK(SCL_FUNCTIONS);

	if(vm_isokendpt(msg->VME_ENDPOINT, &proc) != OK) {
		printf("VM: bogus endpoint VM_EXIT %d\n", msg->VME_ENDPOINT);
		return EINVAL;
	}
	vmp = &vmproc[proc];

	if(!(vmp->vm_flags & VMF_EXITING)) {
		printf("VM: unannounced VM_EXIT %d\n", msg->VME_ENDPOINT);
		return EINVAL;
	}
#if defined(__x86_64__) && defined(__LP64__)
	if (vmp->vm_pt.state==PT64_VM_SEALED) {
		if (msg->m_source!=PM_PROC_NR) return EPERM;
		int r=pt_release_user_root(vmp);
		if (r!=OK) return r;
		vm_dma_owner_lost(vmp->vm_endpoint);
		clear_proc(vmp);
		return OK;
	}
#endif
	if(vmp->vm_flags & VMF_VM_INSTANCE) {
	    vmp->vm_flags &= ~VMF_VM_INSTANCE;
	    num_vm_instances--;
	}

	{
		/* Free pagetable and pages allocated by pt code. */
SANITYCHECK(SCL_DETAIL);
		free_proc(vmp);
SANITYCHECK(SCL_DETAIL);
	} 
SANITYCHECK(SCL_DETAIL);

	/* Reset process slot fields. */
	clear_proc(vmp);

SANITYCHECK(SCL_FUNCTIONS);
	return OK;
}

/*===========================================================================*
 *				do_willexit				     *
 *===========================================================================*/
int do_willexit(message *msg)
{
	int proc;
	struct vmproc *vmp;

	if(vm_isokendpt(msg->VMWE_ENDPOINT, &proc) != OK) {
		printf("VM: bogus endpoint VM_EXITING %d\n",
			msg->VMWE_ENDPOINT);
		return EINVAL;
	}
	vmp = &vmproc[proc];

	vmp->vm_flags |= VMF_EXITING;
	vm_page_owner_lost(vmp->vm_endpoint);

	return OK;
}

int do_procctl(message *msg, int transid)
{
	endpoint_t proc;
	struct vmproc *vmp;

	if(vm_isokendpt(msg->VMPCTL_WHO, &proc) != OK) {
		printf("VM: bogus endpoint VM_PROCCTL %ld\n",
			msg->VMPCTL_WHO);
		return EINVAL;
	}
	vmp = &vmproc[proc];

	switch(msg->VMPCTL_PARAM) {
		case VMPPARAM_CLEAR:
			if(msg->m_source != RS_PROC_NR
				&& msg->m_source != VFS_PROC_NR)
				return EPERM;
#if defined(__x86_64__) && defined(__LP64__)
			/* A native active root needs an independently prepared replacement.
			 * The old image must survive a failed/unsupported exec. */
			if (vmp->vm_pt.state==PT64_VM_SEALED ||
			    vmp->vm_pt.state==PT64_VM_KERNEL_OWNED) return ENOTSUP;
#endif
			free_proc(vmp);
			if(pt_new(&vmp->vm_pt) != OK)
				panic("VMPPARAM_CLEAR: pt_new failed");
			pt_bind(&vmp->vm_pt, vmp);
			return OK;
#if defined(__x86_64__) && defined(__LP64__)
		case VMPPARAM_NATIVE_RS_IMAGE:
		case VMPPARAM_NATIVE_RS_PM_IMAGE_CHECK: {
			const int mediated=msg->VMPCTL_PARAM==VMPPARAM_NATIVE_RS_PM_IMAGE_CHECK;
			const vir_bytes descriptor=msg->VMPCTL_M1;
			const vir_bytes length=msg->VMPCTL_LEN;
			const vir_bytes flags=msg->VMPCTL_FLAGS;
			/* Operation-specific reply: never echo a grant or request
			 * size in the detached release receipt. */
			msg->VMPCTL_M1=msg->VMPCTL_LEN=msg->VMPCTL_FLAGS=0;
			if (msg->m_source!=(mediated ? PM_PROC_NR : RS_PROC_NR) ||
			    msg->VMPCTL_WHO!=RS_PROC_NR ||
			    (mediated ? (flags<NR_BOOT_MODULES || flags>=NR_PROCS) : flags!=0) ||
			    length!=sizeof(struct minix_native_exec_stage) ||
			    descriptor>(vir_bytes)INT_MAX) return EPERM;
			size_t released=0;
			int r=pt_stage_native_rs_image(vmp,(cp_grant_id_t)descriptor,
			    mediated ? (int)flags : -1,&released);
			if (r==ENOTSUP && released>0 && released<=MINIX_NATIVE_RS_RELEASE_MAX_PAGES)
				msg->VMPCTL_LEN=released;
			return r;
		}
		case VMPPARAM_NATIVE_EXEC_STAGE:
			if (msg->m_source!=VFS_PROC_NR || msg->VMPCTL_FLAGS ||
			    msg->VMPCTL_LEN!=sizeof(struct minix_native_exec_stage) ||
			    (vir_bytes)msg->VMPCTL_M1>(vir_bytes)INT_MAX) return EPERM;
		{
			vir_bytes pc, sp;
			int r=pt_stage_native_exec(vmp,(cp_grant_id_t)msg->VMPCTL_M1,&pc,&sp);
			if (r==OK) {
				msg->VMPCTL_M1=pc;
				msg->VMPCTL_LEN=sp;
			}
			return r;
		}
		case VMPPARAM_NATIVE_EXEC_COMMIT:
		case VMPPARAM_NATIVE_EXEC_ABORT:
			if (msg->m_source!=VFS_PROC_NR || msg->VMPCTL_FLAGS ||
			    msg->VMPCTL_M1 || msg->VMPCTL_LEN) return EPERM;
			return msg->VMPCTL_PARAM==VMPPARAM_NATIVE_EXEC_COMMIT ?
				pt_commit_native_exec(vmp) : pt_abort_native_exec(vmp);
#endif
		case VMPPARAM_HANDLEMEM:
		{
			if(msg->m_source != VFS_PROC_NR)
				return EPERM;

                        handle_memory_start(vmp, msg->VMPCTL_M1,
				msg->VMPCTL_LEN, msg->VMPCTL_FLAGS,
                                VFS_PROC_NR, VFS_PROC_NR, transid, 1);

			return SUSPEND;
		}
		default:
			return EINVAL;
	}

	return OK;
}

