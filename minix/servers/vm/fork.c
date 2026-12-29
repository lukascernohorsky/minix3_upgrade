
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
#include <minix/debug.h>
#include <minix/bitmap.h>

#include <string.h>
#include <errno.h>
#include <assert.h>

#include "glo.h"
#include "vm.h"
#include "proto.h"
#include "util.h"
#include "sanitycheck.h"
#include "region.h"
#if defined(__x86_64__) && defined(__LP64__) && defined(MINIX_AMD64_FORK_CLONE_TRIAL)
#include "pt64_vm_boot_image.h"
#endif

/*===========================================================================*
 *				do_fork					     *
 *===========================================================================*/
int do_fork(message *msg)
{
  int r, proc, childproc;
  struct vmproc *vmp, *vmc;
  struct vmproc saved;
  vir_bytes msgaddr;

  SANITYCHECK(SCL_FUNCTIONS);

  if(vm_isokendpt(msg->VMF_ENDPOINT, &proc) != OK) {
	printf("VM: bogus endpoint VM_FORK %d\n", msg->VMF_ENDPOINT);
  SANITYCHECK(SCL_FUNCTIONS);
	return EINVAL;
  }

  childproc = msg->VMF_SLOTNO;
  if(childproc < 0 || childproc >= NR_PROCS) {
	printf("VM: bogus slotno VM_FORK %d\n", msg->VMF_SLOTNO);
  SANITYCHECK(SCL_FUNCTIONS);
	return EINVAL;
  }

  vmp = &vmproc[proc];		/* parent */
  vmc = &vmproc[childproc];	/* child */
#if defined(__x86_64__) && defined(__LP64__)
  /* Active sealed roots cannot yet participate in the common COW
   * fork transaction. Reject before altering either process slot. */
#ifdef MINIX_AMD64_FORK_CLONE_TRIAL
  if (vmp==&vmproc[INIT_PROC_NR] && vmp->vm_pt.state==PT64_VM_SEALED) {
    static struct pt64_vm_boot_page cloned[PT64_BOOT_BIND_PAGES];
    pt_t detached={0};
    size_t count;
    r=pt_clone_boot_root(vmp,&detached,cloned,PT64_BOOT_BIND_PAGES,&count);
    if (r!=OK) return r;
    pt_discard_boot_clone(&detached,cloned,count);
    printf("VM: native INIT detached fork clone verified and released (%u pages)\n",
        (unsigned)count);
    return ENOTSUP; /* no dynamic child admission yet */
  }
#else
  if (vmp->vm_pt.state==PT64_VM_SEALED &&
      (vmp==&vmproc[INIT_PROC_NR] || (proc>=NR_BOOT_MODULES &&
       !vmp->vm_boot && (vmp->vm_flags&VMF_INUSE) && !(vmp->vm_flags&VMF_EXITING)))) {
    if (childproc<NR_BOOT_MODULES || (vmc->vm_flags&VMF_INUSE) ||
        vmc->vm_pt.state!=PT64_VM_EMPTY) return EINVAL;
    struct vmproc saved=*vmc;
    *vmc=*vmp;
    vmc->vm_slot=childproc;
    vmc->vm_endpoint=NONE;
    vmc->vm_boot=NULL;
    vmc->vm_flags=VMF_INUSE;
    vmc->vm_pt=saved.vm_pt;
    vmc->vm_total=vmc->vm_total_max=0;
    vmc->vm_minor_page_fault=vmc->vm_major_page_fault=0;
    /* Cloned pages include the parent's initial heap reserve. Keep its
     * per-process logical break; future growth outside it is not admitted. */
    region_init(&vmc->vm_regions_avl);
    r=pt_commit_boot_fork(vmp,vmc);
    if (r!=OK) { *vmc=saved; return r; }
    acl_fork(vmc);
    msg->VMF_CHILD_ENDPOINT=vmc->vm_endpoint;
    return OK;
  }
#endif
  if (vmp->vm_pt.state==PT64_VM_SEALED ||
      vmp->vm_pt.state==PT64_VM_KERNEL_OWNED) return ENOTSUP;
#endif
  assert(vmc->vm_slot == childproc);
  if (vmc->vm_flags & VMF_INUSE) return EINVAL;
#if defined(__x86_64__) && defined(__LP64__)
  if (vmc->vm_pt.state != PT64_VM_EMPTY) return ENOMEM;
#endif

  /* The child is basically a copy of the parent. */
  saved = *vmc;
  *vmc = *vmp;
  vmc->vm_slot = childproc;
  region_init(&vmc->vm_regions_avl);
  vmc->vm_endpoint = NONE;	/* In case someone tries to use it. */
  vmc->vm_pt = saved.vm_pt;
  vmc->vm_boot = NULL;
  vmc->vm_flags = VMF_INUSE;
  /* Copied regions account for their own resident pages. The child
   * does not inherit the parent's historical usage or fault counts. */
  vmc->vm_total = vmc->vm_total_max = 0;
  vmc->vm_minor_page_fault = vmc->vm_major_page_fault = 0;

#if VMSTATS
  vmc->vm_bytecopies = 0;
#endif

  if(pt_new(&vmc->vm_pt) != OK) {
#if defined(__x86_64__) && defined(__LP64__)
	/* Native allocation failures leave an empty root. */
	assert(vmc->vm_pt.state == PT64_VM_EMPTY);
#else
	/* Legacy pt_new may have allocated a directory and some tables.
	 * Keep the slot's persistent directory, but release partial tables. */
	if (vmc->vm_pt.pt_dir) pt_free(&vmc->vm_pt);
#endif
	goto rollback;
  }

  SANITYCHECK(SCL_DETAIL);

  if(map_proc_copy(vmc, vmp) != OK) {
	printf("VM: fork: map_proc_copy failed\n");
	pt_free(&vmc->vm_pt);
	goto rollback;
  }

  /* Only inherit these flags. */
  vmc->vm_flags &= VMF_INUSE;

  /* Deal with ACLs. */
  acl_fork(vmc);

  /* Tell kernel about the (now successful) FORK. */
  if((r=sys_fork(vmp->vm_endpoint, childproc,
	&vmc->vm_endpoint, PFF_VMINHIBIT, &msgaddr)) != OK) {
        panic("do_fork can't sys_fork: %d", r);
  }

  if((r=pt_bind(&vmc->vm_pt, vmc)) != OK)
	panic("fork can't pt_bind: %d", r);

  {
	vir_bytes vir;
	/* making these messages writable is an optimisation
	 * and its return value needn't be checked.
	 */
	vir = msgaddr;
	if (handle_memory_once(vmc, vir, sizeof(message), 1) != OK)
	    panic("do_fork: handle_memory for child failed\n");
	vir = msgaddr;
	if (handle_memory_once(vmp, vir, sizeof(message), 1) != OK)
	    panic("do_fork: handle_memory for parent failed\n");
  }

  /* Inform caller of new child endpoint. */
  msg->VMF_CHILD_ENDPOINT = vmc->vm_endpoint;

  SANITYCHECK(SCL_FUNCTIONS);
  return OK;

rollback:
  /* No kernel process was created. Preserve the architecture-owned
   * root storage after cleanup, and restore the unused slot metadata. */
  saved.vm_pt = vmc->vm_pt;
  *vmc = saved;
  SANITYCHECK(SCL_FUNCTIONS);
  return ENOMEM;
}
