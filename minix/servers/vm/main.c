
#define _SYSTEM		1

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
#include <minix/const.h>
#include <minix/bitmap.h>
#include <minix/rs.h>
#include <minix/vfsif.h>

#include <sys/exec.h>

#include <libexec.h>
#include <ctype.h>
#include <errno.h>
#include <string.h>
#include <stdio.h>
#include <assert.h>

#define _MAIN 1
#include "glo.h"
#include "proto.h"
#include "util.h"
#include "vm.h"
#include "sanitycheck.h"
#include "boot_module_source.h"

extern int missing_spares;

#include <machine/archtypes.h>
#include <sys/param.h>
#include "kernel/const.h"
#include "kernel/config.h"
#include "kernel/proc.h"

#include <signal.h>
#include <lib.h>

/* Table of calls and a macro to test for being in range. */
struct {
	int (*vmc_func)(message *);	/* Call handles message. */
	const char *vmc_name;			/* Human-readable string. */
} vm_calls[NR_VM_CALLS];

/* Macro to verify call range and map 'high' range to 'base' range
 * (starting at 0) in one. Evaluates to zero-based call number if call
 * number is valid, returns -1 otherwise.
 */
#define CALLNUMBER(c) (((c) >= VM_RQ_BASE && 				\
			(c) < VM_RQ_BASE + ELEMENTS(vm_calls)) ?	\
			((c) - VM_RQ_BASE) : -1)

static int map_service(struct rprocpub *rpub);

static struct rprocpub rprocpub[NR_SYS_PROCS];
int __vm_init_fresh;

/* SEF functions and variables. */
static void sef_local_startup(void);
static int sef_cb_init_lu_restart(int type, sef_init_info_t *info);
static int sef_cb_init_fresh(int type, sef_init_info_t *info);
static void sef_cb_signal_handler(int signo);

void init_vm(void);

int do_sef_init_request(message *);

/*===========================================================================*
 *				is_first_time				     *
 *===========================================================================*/
static int is_first_time(void)
{
	struct proc rs_proc;
	int r;

	if ((r = sys_getproc(&rs_proc, RS_PROC_NR)) != OK)
		panic("VM: couldn't get RS process data: %d", r);

	return RTS_ISSET(&rs_proc, RTS_BOOTINHIBIT);
}

/*===========================================================================*
 *				main					     *
 *===========================================================================*/
int main(void);

int main(void)
{
  message msg;
  int result, who_e, rcv_sts;
  int caller_slot;

  /* Initialize system so that all processes are runnable the first time. */
  if (is_first_time()) {
	init_vm();
	__vm_init_fresh=1;
  }

  /* SEF local startup. */
  sef_local_startup();
  __vm_init_fresh=0;

  SANITYCHECK(SCL_TOP);

  /* This is VM's main loop. */
  while (TRUE) {
	int r, c;
	int type;
	int transid = 0;	/* VFS transid if any */

	SANITYCHECK(SCL_TOP);
	if(missing_spares > 0) {
		alloc_cycle();	/* mem alloc code wants to be called */
	}

  	if ((r=sef_receive_status(ANY, &msg, &rcv_sts)) != OK)
		panic("sef_receive_status() error: %d", r);

#if defined(__x86_64__) && defined(__LP64__)
	/* A subsequent VM event is a safe time to reap finalized exec
	 * predecessors; the exact active-root check confirms completion. */
	pt_reap_native_exec();
#endif

	if (is_ipc_notify(rcv_sts)) {
		/* Unexpected ipc_notify(). */
		printf("VM: ignoring ipc_notify() from %d\n", msg.m_source);
		continue;
	}
	who_e = msg.m_source;
	if(vm_isokendpt(who_e, &caller_slot) != OK) {
		/* A delivered kernel fault may outlive its original endpoint.
		 * Never interpret the recycled slot as a new requester. */
		if (msg.m_type==VM_PAGEFAULT &&
		    IPC_STATUS_FLAGS_TEST(rcv_sts, IPC_FLG_MSG_FROM_KERNEL))
			continue;
		panic("invalid caller %d", who_e);
	}

	/* We depend on this being false for the initialized value. */
	assert(!IS_VFS_FS_TRANSID(transid));

	type = msg.m_type;
	c = CALLNUMBER(type);
	result = ENOSYS; /* Out of range or restricted calls return this. */

	transid = TRNS_GET_ID(msg.m_type);

	if((msg.m_source == VFS_PROC_NR) && IS_VFS_FS_TRANSID(transid)) {
		/* If it's a request from VFS, it might have a transaction id. */
		msg.m_type = TRNS_DEL_ID(msg.m_type);

		/* Calls that use the transid */
		result = do_procctl(&msg, transid);
	} else if(msg.m_type == RS_INIT && msg.m_source == RS_PROC_NR) {
		result = do_sef_init_request(&msg);
		if(result != OK) panic("do_sef_init_request failed!\n");
		result = SUSPEND;	/* do not reply to RS */
	} else if (msg.m_type == VM_PAGEFAULT) {
		if (!IPC_STATUS_FLAGS_TEST(rcv_sts, IPC_FLG_MSG_FROM_KERNEL)) {
			printf("VM: process %d faked VM_PAGEFAULT "
					"message!\n", msg.m_source);
			continue; /* only the kernel may publish a fault */
		}
		do_pagefaults(&msg);
		/*
		 * do not reply to this call, the caller is unblocked by
		 * a sys_vmctl() call in do_pagefaults if success. VM panics
		 * otherwise
		 */
		continue;
	} else if(c < 0 || !vm_calls[c].vmc_func) {
		/* out of range or missing callnr */
	} else {
		if (acl_check(&vmproc[caller_slot], c) != OK) {
			printf("VM: unauthorized %s by %d\n",
					vm_calls[c].vmc_name, who_e);
		} else {
			SANITYCHECK(SCL_FUNCTIONS);
			result = vm_calls[c].vmc_func(&msg);
			SANITYCHECK(SCL_FUNCTIONS);
		}
	}

	/* Send reply message, unless the return code is SUSPEND,
	 * which is a pseudo-result suppressing the reply message.
	 */
	if(result != SUSPEND) {
		msg.m_type = result;

		assert(!IS_VFS_FS_TRANSID(transid));

		if((r=ipc_send(who_e, &msg)) != OK) {
			printf("VM: couldn't send %d to %d (err %d)\n",
				msg.m_type, who_e, r);
			panic("ipc_send() error");
		}
	}
  }
  return(OK);
}

static void sef_cb_lu_state_changed(int old_state, int state)
{
/* Called whenever the live-update state changes. We need to restore certain
 * state in the old VM instance after a live update has failed, because some
 * but not all memory is shared between the two VM instances.
 */
  struct vmproc *vmp;

  if (state == SEF_LU_STATE_NULL) {
	/* Undo some of the changes that may have been made by the new VM
	 * instance.  If the new VM instance is us, nothing happens.
	 */
	vmp = &vmproc[VM_PROC_NR];

	/* Rebind page tables. */
	pt_bind(&vmp->vm_pt, vmp);
	pt_clearmapcache();

	/* Readjust process references. */
	adjust_proc_refs();
  }
}

static void sef_local_startup(void)
{
	/* Register init callbacks. */
	sef_setcb_init_fresh(sef_cb_init_fresh);
	sef_setcb_init_lu(sef_cb_init_lu_restart);
	sef_setcb_init_restart(sef_cb_init_lu_restart);
	/* In order to avoid a deadlock at boot time, send the first RS_INIT
	 * reply to RS asynchronously. After that, use sendrec as usual.
	 */
	if (__vm_init_fresh)
		sef_setcb_init_response(sef_cb_init_response_rs_asyn_once);

	/* Register live update callbacks. */
	sef_setcb_lu_state_changed(sef_cb_lu_state_changed);

	/* Register signal callbacks. */
	sef_setcb_signal_handler(sef_cb_signal_handler);

	/* Let SEF perform startup. */
	sef_startup();
}

static int sef_cb_init_fresh(int type, sef_init_info_t *info)
{
	int s, i;

	/* Map all the services in the boot image. */
	if((s = sys_safecopyfrom(RS_PROC_NR, info->rproctab_gid, 0,
		(vir_bytes) rprocpub, sizeof(rprocpub))) != OK) {
		panic("vm: sys_safecopyfrom (rs) failed: %d", s);
	}

	for(i=0;i < NR_BOOT_PROCS;i++) {
		if(rprocpub[i].in_use) {
			if((s = map_service(&rprocpub[i])) != OK) {
				panic("unable to map service: %d", s);
			}
		}
	}

	return(OK);
}

struct vmproc *vm_init_boot_proc(endpoint_t ep_nr)
{
	struct boot_image *ip;

	for (ip = &kernel_boot_info.boot_procs[0];
		ip < &kernel_boot_info.boot_procs[NR_BOOT_PROCS]; ip++) {
		struct vmproc *vmp;

		if(ip->proc_nr != ep_nr) continue;

		if(ip->proc_nr >= _NR_PROCS || ip->proc_nr < 0)
			panic("proc: %d", ip->proc_nr);

		vmp = &vmproc[ip->proc_nr];
		assert(!(vmp->vm_flags & VMF_INUSE));	/* no double procs */
		clear_proc(vmp);
		vmp->vm_flags = VMF_INUSE;
		vmp->vm_endpoint = ip->endpoint;
		vmp->vm_boot = ip;

		return vmp;
	}

	panic("no init_proc");
}

#if defined(__x86_64__) && defined(__LP64__)
#include "pt64_vm_boot_image.h"

/* Serialized boot only. init_vm stops on failure. Never recycle frames
 * once the kernel may have published a root referencing them. */
static int vm_start_boot_service(struct vmproc *vmp)
{
	static struct pt64_vm_boot_page pages[PT64_SERVICE_BIND_PAGES];
	struct pt64_vm_boot_service service;
	int r;

	if (!vmp || !vmp->vm_boot || vmp->vm_slot == VM_PROC_NR)
		return EINVAL;
	r = pt_new(&vmp->vm_pt);
	if (r != OK) return r;
	r = pt_prepare_service(vmp, pages, PT64_SERVICE_BIND_PAGES, &service);
	if (r != OK) return r;
#ifndef MINIX_AMD64_VM_BOOT_FIXTURE
	int track_regions = vmp->vm_slot==INIT_PROC_NR || vmp->vm_slot==RS_PROC_NR;
	if (track_regions && (r=pt_record_boot_regions(vmp))!=OK)
		return r;
#endif
	r = pt_bind_boot(vmp, pages, &service);
	if (r != OK) {
#ifndef MINIX_AMD64_VM_BOOT_FIXTURE
		if (track_regions) map_boot_regions_clear(vmp);
#endif
		return r;
	}
	r = sys_vmctl(vmp->vm_endpoint, VMCTL_BOOTINHIBIT_CLEAR, 0);
	if (r != OK) return r;
#ifndef MINIX_AMD64_VM_BOOT_FIXTURE
	if (track_regions && (r=pt_verify_boot_regions(vmp))!=OK)
		return r;
#endif
	/* Validate the real kernel root before the initial service can be
	 * released by RS. The VM-private construction arena is not enough. */
	pt_assert(&vmp->vm_pt);
	if (pt_checkrange(&vmp->vm_pt, service.image.pc, 1, 0) != OK ||
	    pt_checkrange(&vmp->vm_pt, service.image.pc, 1, 1) != EACCES ||
	    pt_checkrange(&vmp->vm_pt, service.image.stack_low,
	        service.image.stack_high-service.image.stack_low, 1) != OK ||
	    pt_checkrange(&vmp->vm_pt, service.image.stack_low-VM_PAGE_SIZE,
	        VM_PAGE_SIZE, 0) != EFAULT ||
	    pt_checkrange(&vmp->vm_pt, vmp->vm_boot_heap_floor,
	        vmp->vm_boot_heap_limit-vmp->vm_boot_heap_floor, 1) != OK)
		return EFAULT;
	return OK;
}
#else
struct vm_exec_info {
	struct exec_info execi;
	struct boot_image *ip;
	struct vmproc *vmp;
};

static int libexec_copy_physcopy(struct exec_info *execi,
	off_t off, vir_bytes vaddr, size_t len)
{
	phys_bytes source;
	struct vm_exec_info *ei = execi->opaque;
	int r = vm_boot_module_range(ei->ip, off, len, &source);
	if (r != OK || !len)
		return r;
	return sys_physcopy(NONE, source, execi->proc_e, vaddr, len, 0);
}

static void boot_alloc(struct exec_info *execi, off_t vaddr,
	size_t len, int flags)
{
	struct vmproc *vmp = ((struct vm_exec_info *) execi->opaque)->vmp;

	if(!(map_page_region(vmp, vaddr, 0, len,
		VR_ANON | VR_WRITABLE | VR_UNINITIALIZED, flags,
		&mem_type_anon))) {
		panic("VM: exec: map_page_region for boot process failed");
	}
}

static int libexec_alloc_vm_prealloc(struct exec_info *execi,
	vir_bytes vaddr, size_t len)
{
	boot_alloc(execi, vaddr, len, MF_PREALLOC);
	return OK;
}

static int libexec_alloc_vm_ondemand(struct exec_info *execi,
	vir_bytes vaddr, size_t len)
{
	boot_alloc(execi, vaddr, len, 0);
	return OK;
}

static void exec_bootproc(struct vmproc *vmp, struct boot_image *ip)
{
	struct vm_exec_info vmexeci;
	struct exec_info *execi = &vmexeci.execi;
	/* libexec need proper alignment for casting to structures */
	char hdr[VM_PAGE_SIZE] __aligned(8);
	size_t hdr_len;
	phys_bytes hdr_source;
	off_t image_size;

	size_t frame_size = 0;	/* Size of the new initial stack. */
	int argc = 0;		/* Argument count. */
	int envc = 0;		/* Environment count */
	char overflow = 0;	/* No overflow yet. */
	struct ps_strings *psp;

	minix_stack_ptr_t vsp = 0;	/* (virtual) Stack pointer in new address space. */
	char *argv[] = { ip->proc_name, NULL };
	char *envp[] = { NULL };
	char *path = ip->proc_name;
	char frame[VM_PAGE_SIZE] __aligned(sizeof(void *));

	memset(&vmexeci, 0, sizeof(vmexeci));

	/* Validate and copy only the actual module header before touching the
	 * new process address space. The following module may be adjacent. */
	if (vm_boot_module_file_size(ip, &image_size) != OK ||
	    vm_boot_module_header_bytes(ip, sizeof(hdr), &hdr_len) != OK ||
	    vm_boot_module_range(ip, 0, hdr_len, &hdr_source) != OK ||
	    sys_physcopy(NONE, hdr_source, SELF, (vir_bytes)hdr, hdr_len, 0) != OK)
		panic("can't look at boot proc header");

	if(pt_new(&vmp->vm_pt) != OK)
		panic("VM: no new pagetable");

	if(pt_bind(&vmp->vm_pt, vmp) != OK)
		panic("VM: pt_bind failed");

	execi->stack_high = kernel_boot_info.user_sp;
	execi->stack_size = DEFAULT_STACK_LIMIT;
	execi->proc_e = vmp->vm_endpoint;
	execi->hdr = hdr;
	execi->hdr_len = hdr_len;
	strlcpy(execi->progname, ip->proc_name, sizeof(execi->progname));
	execi->frame_len = 0;
	execi->opaque = &vmexeci;
	execi->filesize = image_size;

	vmexeci.ip = ip;
	vmexeci.vmp = vmp;

	/* callback functions and data */
	execi->copymem = libexec_copy_physcopy;
	execi->clearproc = NULL;
	execi->clearmem = libexec_clear_sys_memset;
	execi->allocmem_prealloc_junk = libexec_alloc_vm_prealloc;
	execi->allocmem_prealloc_cleared = libexec_alloc_vm_prealloc;
	execi->allocmem_ondemand = libexec_alloc_vm_ondemand;

	if (libexec_load_elf(execi) != OK)
		panic("vm: boot process load of process %s (ep=%d) failed\n", 
			execi->progname, vmp->vm_endpoint);

	/* Setup a minimal stack. */
	minix_stack_params(path, argv, envp, &frame_size, &overflow, &argc,
		&envc);

	/* The party is off if there is an overflow, or it is too big for our
	 * pre-allocated space. */
	if(overflow || frame_size > sizeof(frame))
		panic("vm: could not alloc stack for boot process %s (ep=%d)\n",
			execi->progname, vmp->vm_endpoint);

	minix_stack_fill(path, argc, argv, envc, envp, frame_size, frame, &vsp,
		&psp);

	if(handle_memory_once(vmp, vsp, frame_size, 1) != OK)
		panic("vm: could not map stack for boot process %s (ep=%d)\n",
			execi->progname, vmp->vm_endpoint);

	if(sys_datacopy(SELF, (vir_bytes)frame, vmp->vm_endpoint, vsp, frame_size) != OK)
		panic("vm: could not copy stack for boot process %s (ep=%d)\n",
			execi->progname, vmp->vm_endpoint);

	if(sys_exec(vmp->vm_endpoint, (vir_bytes)vsp,
		   (vir_bytes)execi->progname, execi->pc,
		   vsp + ((vir_bytes)psp - (vir_bytes)frame)) != OK)
		panic("vm: boot process exec of process %s (ep=%d) failed\n",
			execi->progname,vmp->vm_endpoint);

	/* make it runnable */
	if(sys_vmctl(vmp->vm_endpoint, VMCTL_BOOTINHIBIT_CLEAR, 0) != OK)
		panic("VMCTL_BOOTINHIBIT_CLEAR failed");
}

#endif

static int do_procctl_notrans(message *msg)
{
	int transid = 0;

	assert(!IS_VFS_FS_TRANSID(transid));

	return do_procctl(msg, transid);
}

/* Shared with the native boot qualification image. The kernel record must
 * have been obtained through SYS_GETINFO before initializing any slots. */
void vm_init_boot_tables(void)
{
	int i;
	static struct memory mem_chunks[NR_MEMS];

	/* Sanity check */
	assert(kernel_boot_info.mmap_size > 0);
	assert(kernel_boot_info.mods_with_kernel > 0);
#if defined(__x86_64__)
	if (!minix_amd64_services_valid(kernel_boot_info.module_list,
	    kernel_boot_info.mods_with_kernel, kernel_boot_info.kern_mod,
	    NR_BOOT_MODULES) ||
	    kernel_boot_info.mmap_size <= 0 || kernel_boot_info.mmap_size > MAXMEMMAP)
		panic("vm: invalid native boot record count");
#endif

	/* Get chunks of available memory. */
	get_mem_chunks(mem_chunks);

	/* Set table to 0. This invalidates all slots (clear VMF_INUSE). */
	memset(vmproc, 0, sizeof(vmproc));

	for(i = 0; i < ELEMENTS(vmproc); i++) {
		vmproc[i].vm_slot = i;
	}

	/* Initialize ACL data structures. */
	acl_init();

	/* region management initialization. */
	map_region_init();

	/* Initialize tables to all physical memory. */
	mem_init(mem_chunks);

	/* Architecture-dependent initialization. */
	vm_init_boot_proc(VM_PROC_NR);
	pt_init();
}

void vm_start_boot_services(void)
{
	struct boot_image *ip;

	/* Give these processes their own page table. */
	for (ip = &kernel_boot_info.boot_procs[0];
		ip < &kernel_boot_info.boot_procs[NR_BOOT_PROCS]; ip++) {
		struct vmproc *vmp;

		if(ip->proc_nr < 0) continue;

		assert(ip->start_addr);

		/* VM has already been set up by the kernel and pt_init().
		 * Any other boot process is already in memory and is set up
		 * here.
		 */
		if(ip->proc_nr == VM_PROC_NR) continue;

		vmp = vm_init_boot_proc(ip->proc_nr);

#if defined(__x86_64__) && defined(__LP64__)
		/* Native module aliases remain pinned in the bootstrap root.
		 * These frames were excluded from the allocator's free map. */
		int s = vm_start_boot_service(vmp);
		if (s != OK)
			panic("VM: native boot of %s failed (%d)", ip->proc_name, s);
#else
		exec_bootproc(vmp, ip);

		/* Free the file blob */
		assert(!(ip->start_addr % VM_PAGE_SIZE));
		ip->len = roundup(ip->len, VM_PAGE_SIZE);
		free_mem(ABS2CLICK(ip->start_addr), ABS2CLICK(ip->len));
#endif
	}
}

void init_vm(void)
{
	int s;
	extern void __minix_init(void);
#if defined(__x86_64__)
	struct minix_amd64_boot_module *mod;
#else
	multiboot_module_t *mod;
#endif
	vir_bytes kern_dyn, kern_static;

#if SANITYCHECKS
	incheck = nocheck = 0;
#endif

	/* Retrieve various crucial boot parameters */
	if(OK != (s=sys_getkinfo(&kernel_boot_info))) {
		panic("couldn't get bootinfo: %d", s);
	}

	/* Turn file mmap on? */
	enable_filemap=1;	/* yes by default */
	env_parse("filemap", "d", 0, &enable_filemap, 0, 1);

	vm_init_boot_tables();

	/* Acquire kernel ipc vectors that weren't available
	 * before VM had determined kernel mappings
	 */
	__minix_init();

	/* The kernel's freelist does not include boot-time modules; let
	 * the allocator know that the total memory is bigger.
	 */
#if defined(__x86_64__)
	for (int ordinal = 0; ordinal < NR_BOOT_MODULES; ++ordinal) {
		int idx = minix_amd64_service_index(ordinal,
		    kernel_boot_info.mods_with_kernel, kernel_boot_info.kern_mod);
		if (idx < 0)
			panic("vm: invalid native module index");
		mod = &kernel_boot_info.module_list[idx];
		struct boot_image *service = &kernel_boot_info.boot_procs[NR_TASKS + ordinal];
		phys_bytes len = mod->mod_end - mod->mod_start;
		if (service->start_addr != mod->mod_start || service->len != len)
			panic("vm: native service module mismatch");
#else
	for (mod = &kernel_boot_info.module_list[0];
		mod < &kernel_boot_info.module_list[kernel_boot_info.mods_with_kernel-1]; mod++) {
		phys_bytes len = mod->mod_end-mod->mod_start+1;
#endif
		len = roundup(len, VM_PAGE_SIZE);
		mem_add_total_pages(len/VM_PAGE_SIZE);
	}

	kern_dyn = kernel_boot_info.kernel_allocated_bytes_dynamic;
	kern_static = kernel_boot_info.kernel_allocated_bytes;
	kern_static = roundup(kern_static, VM_PAGE_SIZE);
	mem_add_total_pages((kern_dyn + kern_static)/VM_PAGE_SIZE);

	vm_start_boot_services();

	/* Set up table of calls. */
#define CALLMAP(code, func) { int _cmi;		      \
	_cmi=CALLNUMBER(code);				\
	assert(_cmi >= 0);					\
	assert(_cmi < NR_VM_CALLS);		\
	vm_calls[_cmi].vmc_func = (func); 	      \
	vm_calls[_cmi].vmc_name = #code;	      \
}

	/* Set call table to 0. This invalidates all calls (clear
	 * vmc_func).
	 */
	memset(vm_calls, 0, sizeof(vm_calls));

	/* Basic VM calls. */
	CALLMAP(VM_MMAP, do_mmap);
	CALLMAP(VM_MUNMAP, do_munmap);
	CALLMAP(VM_MAP_PHYS, do_map_phys);
	CALLMAP(VM_UNMAP_PHYS, do_munmap);

	/* Calls from PM. */
	CALLMAP(VM_EXIT, do_exit);
	CALLMAP(VM_FORK, do_fork);
	CALLMAP(VM_BRK, do_brk);
	CALLMAP(VM_WILLEXIT, do_willexit);

	CALLMAP(VM_PROCCTL, do_procctl_notrans);

	/* Calls from VFS. */
	CALLMAP(VM_VFS_REPLY, do_vfs_reply);
	CALLMAP(VM_VFS_MMAP, do_vfs_mmap);

	/* Calls from RS */
	CALLMAP(VM_RS_SET_PRIV, do_rs_set_priv);
	CALLMAP(VM_RS_PREPARE, do_rs_prepare);
	CALLMAP(VM_RS_UPDATE, do_rs_update);
	CALLMAP(VM_RS_MEMCTL, do_rs_memctl);

	/* Generic calls. */
	CALLMAP(VM_REMAP, do_remap);
	CALLMAP(VM_REMAP_RO, do_remap);
	CALLMAP(VM_GETPHYS, do_get_phys);
	CALLMAP(VM_SHM_UNMAP, do_munmap);
	CALLMAP(VM_GETREF, do_get_refcount);
	CALLMAP(VM_INFO, do_info);

	/* Cache blocks. */
	CALLMAP(VM_MAPCACHEPAGE, do_mapcache);
	CALLMAP(VM_SETCACHEPAGE, do_setcache);
	CALLMAP(VM_FORGETCACHEPAGE, do_forgetcache);
	CALLMAP(VM_CLEARCACHE, do_clearcache);

	/* getrusage */
	CALLMAP(VM_GETRUSAGE, do_getrusage);

	/* Mark VM instances. */
	num_vm_instances = 1;
	vmproc[VM_PROC_NR].vm_flags |= VMF_VM_INSTANCE;

	/* Let SEF know about VM mmapped regions. */
	s = sef_llvm_add_special_mem_region((void*)VM_OWN_HEAPBASE,
	    VM_OWN_MMAPTOP-VM_OWN_HEAPBASE, "%MMAP_ALL");
	if(s < 0) {
	    printf("VM: st_add_special_mmapped_region failed %d\n", s);
	}
}

/*===========================================================================*
 *			      sef_cb_init_vm_multi_lu			     *
 *===========================================================================*/
static int sef_cb_init_vm_multi_lu(int type, sef_init_info_t *info)
{
	message m;
	int i, r;
	ipc_filter_el_t ipc_filter[IPCF_MAX_ELEMENTS];
	int num_elements;

	if(type != SEF_INIT_LU || !(info->flags & SEF_LU_MULTI)) {
	    return OK;
	}

	/* If this is a multi-component update, we need to perform the update
	 * for services that need to be updated. In addition, make sure VM
	 * can only receive messages from RS, tasks, and other services being
	 * updated until RS specifically sends a special update cancel message.
	 * This is necessary to limit the number of VM state changes to support
	 * rollback. Allow only safe message types for safe updates.
	 */
	memset(ipc_filter, 0, sizeof(ipc_filter));
	num_elements = 0;
	ipc_filter[num_elements].flags = IPCF_MATCH_M_SOURCE;
	ipc_filter[num_elements++].m_source = RS_PROC_NR;
	if((r = sys_safecopyfrom(RS_PROC_NR, info->rproctab_gid, 0,
	    (vir_bytes) rprocpub, NR_SYS_PROCS*sizeof(struct rprocpub))) != OK) {
	    panic("sys_safecopyfrom failed: %d", r);
	}
	m.m_source = VM_PROC_NR;
	for(i=0;i < NR_SYS_PROCS;i++) {
	    if(rprocpub[i].in_use && rprocpub[i].old_endpoint != NONE) {
	        if(num_elements <= IPCF_MAX_ELEMENTS-5) {
                    /* VM_BRK is needed for normal operation during the live
                     * update.  VM_INFO is needed for state transfer in the
                     * light of holes.  Pagefaults and handle-memory requests
                     * are blocked intentionally, as handling these would
                     * prevent VM from being able to roll back.
                     */
	            ipc_filter[num_elements].flags = IPCF_MATCH_M_SOURCE | IPCF_MATCH_M_TYPE;
	            ipc_filter[num_elements].m_source = rprocpub[i].old_endpoint;
	            ipc_filter[num_elements++].m_type = VM_BRK;
	            ipc_filter[num_elements].flags = IPCF_MATCH_M_SOURCE | IPCF_MATCH_M_TYPE;
	            ipc_filter[num_elements].m_source = rprocpub[i].new_endpoint;
	            ipc_filter[num_elements++].m_type = VM_BRK;
	            ipc_filter[num_elements].flags = IPCF_MATCH_M_SOURCE | IPCF_MATCH_M_TYPE;
	            ipc_filter[num_elements].m_source = rprocpub[i].old_endpoint;
	            ipc_filter[num_elements++].m_type = VM_INFO;
	            ipc_filter[num_elements].flags = IPCF_MATCH_M_SOURCE | IPCF_MATCH_M_TYPE;
	            ipc_filter[num_elements].m_source = rprocpub[i].new_endpoint;
	            ipc_filter[num_elements++].m_type = VM_INFO;
	            /* Make sure we can talk to any RS instance. */
	            if(rprocpub[i].old_endpoint == RS_PROC_NR) {
	                ipc_filter[num_elements].flags = IPCF_MATCH_M_SOURCE;
	                ipc_filter[num_elements++].m_source = rprocpub[i].new_endpoint;
	            }
	            else if(rprocpub[i].new_endpoint == RS_PROC_NR) {
	                ipc_filter[num_elements].flags = IPCF_MATCH_M_SOURCE;
	                ipc_filter[num_elements++].m_source = rprocpub[i].old_endpoint;
	            }
	        }
	        else {
	            printf("sef_cb_init_vm_multi_lu: skipping ipc filter elements for %d and %d\n",
	                rprocpub[i].old_endpoint, rprocpub[i].new_endpoint);
	        }
	        if(rprocpub[i].sys_flags & SF_VM_UPDATE) {
	            m.m_lsys_vm_update.src = rprocpub[i].new_endpoint;
	            m.m_lsys_vm_update.dst = rprocpub[i].old_endpoint;
	            m.m_lsys_vm_update.flags = rprocpub[i].sys_flags;
	            r = do_rs_update(&m);
	            if(r != OK && r != SUSPEND) {
	                printf("sef_cb_init_vm_multi_lu: do_rs_update failed: %d", r);
	            }
	        }
	    }
	}

	r = sys_statectl(SYS_STATE_ADD_IPC_WL_FILTER, ipc_filter, num_elements*sizeof(ipc_filter_el_t));
	if(r != OK) {
	    printf("sef_cb_init_vm_multi_lu: sys_statectl failed: %d", r);
	}

	return OK;
}

/*===========================================================================*
 *			     sef_cb_init_lu_restart			     *
 *===========================================================================*/
static int sef_cb_init_lu_restart(int type, sef_init_info_t *info)
{
/* Restart the vm server. */
        int r;
        endpoint_t old_e;
        int old_p;
        struct vmproc *old_vmp, *new_vmp;

        /* Perform default state transfer first. */
        if(type == SEF_INIT_LU) {
		sef_setcb_init_restart(SEF_CB_INIT_RESTART_STATEFUL);
		r = SEF_CB_INIT_LU_DEFAULT(type, info);
        }
        else {
		r = SEF_CB_INIT_RESTART_STATEFUL(type, info);
        }
        if(r != OK) {
		return r;
        }

	/* Lookup slots for old process. */
	old_e = info->old_endpoint;
	if(vm_isokendpt(old_e, &old_p) != OK) {
		printf("sef_cb_init_lu_restart: bad old endpoint %d\n", old_e);
		return EINVAL;
	}
	old_vmp = &vmproc[old_p];
	new_vmp = &vmproc[VM_PROC_NR];

	/* Swap proc slots and dynamic data. */
	if((r = swap_proc_slot(old_vmp, new_vmp)) != OK) {
		printf("sef_cb_init_lu_restart: swap_proc_slot failed\n");
		return r;
	}
        if((r = swap_proc_dyn_data(old_vmp, new_vmp, 0)) != OK) {
		printf("sef_cb_init_lu_restart: swap_proc_dyn_data failed\n");
		return r;
	}

	/* Rebind page tables. */
	pt_bind(&new_vmp->vm_pt, new_vmp);
	pt_bind(&old_vmp->vm_pt, old_vmp);
	pt_clearmapcache();

	/* Adjust process references. */
	adjust_proc_refs();

	/* Handle multi-component live update when necessary. */
	return sef_cb_init_vm_multi_lu(type, info);
}

/*===========================================================================*
 *                         sef_cb_signal_handler                             *
 *===========================================================================*/
static void sef_cb_signal_handler(int signo)
{
	/* Check for known kernel signals, ignore anything else. */
	switch(signo) {
		/* There is a pending memory request from the kernel. */
		case SIGKMEM:
			do_memory();
		break;
	}

	/* It can happen that we get stuck receiving signals
	 * without sef_receive() returning. We could need more memory
	 * though.
	 */
	if(missing_spares > 0) {
		alloc_cycle();	/* pagetable code wants to be called */
	}

	pt_clearmapcache();
}

/*===========================================================================*
 *                             map_service                                   *
 *===========================================================================*/
static int map_service(struct rprocpub *rpub)
{
/* Map a new service by initializing its call mask. */
	int r, proc_nr;

	if ((r = vm_isokendpt(rpub->endpoint, &proc_nr)) != OK) {
		return r;
	}

	/* Copy the call mask. */
	acl_set(&vmproc[proc_nr], rpub->vm_call_mask, !IS_RPUB_BOOT_USR(rpub));

	return(OK);
}
