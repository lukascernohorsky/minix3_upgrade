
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
#include <minix/debug.h>

#include <machine/vmparam.h>

#include <sys/mman.h>
#include <sys/param.h>

#include <errno.h>
#include <assert.h>
#include <string.h>
#include <stdio.h>
#include <fcntl.h>
#include <stdint.h>

#include "glo.h"
#include "proto.h"
#include "util.h"
#include "region.h"
#include "checked_range.h"


static struct vir_region *mmap_region(struct vmproc *vmp, vir_bytes addr,
	u32_t vmm_flags, size_t len, u32_t vrflags,
	mem_type_t *mt, int execpriv)
{
	u32_t mfflags = 0;
	struct vir_region *vr = NULL;
	uint64_t rounded;

	if(vmm_flags & MAP_LOWER16M) vrflags |= VR_LOWER16MB;
	if(vmm_flags & MAP_LOWER1M)  vrflags |= VR_LOWER1MB;
	if(vmm_flags & MAP_ALIGNMENT_64KB) vrflags |= VR_PHYS64K;
	if(vmm_flags & MAP_PREALLOC) mfflags |= MF_PREALLOC;
	if(vmm_flags & MAP_UNINITIALIZED) {
		if(!execpriv) return NULL;
		vrflags |= VR_UNINITIALIZED;
	}

	if (!len || !vm_checked_round_up(len, VM_PAGE_SIZE,
	    (vir_bytes)-1, &rounded))
		return NULL;
	len = (size_t)rounded;
	if ((vmm_flags & MAP_FIXED) && addr % VM_PAGE_SIZE)
		return NULL;

	if (addr && (vmm_flags & MAP_FIXED)) {
		int r = map_unmap_range(vmp, addr, len);
		if(r != OK) {
			printf("mmap_region: map_unmap_range failed (%d)\n", r);
			return NULL;
		}
	}

	if (addr || (vmm_flags & MAP_FIXED)) {
		/* An address is given, first try at that address. */
		vr = map_page_region(vmp, addr, 0, len,
			vrflags, mfflags, mt);
		if(!vr && (vmm_flags & MAP_FIXED))
			return NULL;
	}

	if (!vr) {
		/* No address given or address already in use. */
		vr = map_page_region(vmp, VM_MMAPBASE, VM_MMAPTOP, len,
			vrflags, mfflags, mt);
	}

	return vr;
}

static int mmap_file(struct vmproc *vmp,
	int vmfd, off_t file_offset, int flags,
	ino_t ino, dev_t dev, u64_t filesize, vir_bytes addr, vir_bytes len,
	vir_bytes *retaddr, u16_t clearend, int writable, int mayclosefd,
	int *adopted)
{
/* VFS has replied to a VMVFSREQ_FDLOOKUP request. */
	struct vir_region *vr;
	u64_t page_offset;
	uint64_t base, rounded;
	int result = OK;
	int prefill = 1;
	u32_t vrflags = 0;

	if(writable) vrflags |= VR_WRITABLE;

	/* File offsets are signed; align the length plus intra-page offset
	 * without wrapping the guest's virtual address width. */
	/* File regions cannot be prefaulted before a file reference exists. */
	if (flags & MAP_PREALLOC) return EINVAL;
	/* Only the original final page can carry executable zero-tail bytes. */
	if (clearend >= VM_PAGE_SIZE || (clearend && (flags & MAP_SHARED)))
		return EINVAL;
	if (file_offset < 0)
		return EINVAL;
	page_offset = file_offset % VM_PAGE_SIZE;
	if (!vm_checked_page_range(page_offset, len, VM_PAGE_SIZE,
	    (vir_bytes)-1, &base, &rounded))
		return EINVAL;
	file_offset -= page_offset;
	len = (vir_bytes)rounded;
	if ((u64_t)file_offset > INT64_MAX || len > (u64_t)INT64_MAX-(u64_t)file_offset)
		return EINVAL;

	/* All numbers should be page-aligned now. */
	assert(!(len % VM_PAGE_SIZE));
	assert(!(filesize % VM_PAGE_SIZE));
	assert(!(file_offset % VM_PAGE_SIZE));

#if 0
	/* XXX ld.so relies on longer-than-file mapping */
	if((u64_t) len + file_offset > filesize) {
		printf("VM: truncating mmap dev 0x%x ino %d beyond file size in %d; offset %llu, len %lu, size %llu; ",
			dev, ino, vmp->vm_endpoint,
			file_offset, len, filesize);
		len = filesize - file_offset;
		return EINVAL;
	}
#endif

#if defined(__x86_64__) && defined(__LP64__) && defined(MINIX_AMD64_NATIVE_FILE_MMAP_TRIAL)
	if (vmp->vm_pt.state==PT64_VM_SEALED) {
		/* The initial qualification covers only bounded ordinary user
		 * mappings of readable regular files. Leave executable, fixed,
		 * third-party and writable shared mappings on the old refusal. */
		if (vmp->vm_slot<NR_BOOT_MODULES || !vm_native_user_anon_owner(vmp) ||
		    !mayclosefd || !adopted || addr || page_offset || clearend ||
		    dev==NO_DEV || ino==VMC_NO_INODE || len>1024*VM_PAGE_SIZE ||
		    (flags!=MAP_PRIVATE && flags!=MAP_SHARED) ||
		    (flags==MAP_SHARED && writable)) return ENOTSUP;
		vr=map_page_region(vmp,MINIX_AMD64_USER_ANON_BASE,
		    MINIX_AMD64_USER_ANON_END,len,vrflags,0,&mem_type_mappedfile);
		/* Publication requires the ordinary delivered page fault (or
		 * independently verified cache reference), not an eager guess. */
		prefill=0;
	} else
#endif
		vr=mmap_region(vmp, addr, flags, len, vrflags, &mem_type_mappedfile, 0);
	if (!vr) {
		result = ENOMEM;
	} else {
		result = mappedfile_setfile(vr, vmfd,
			file_offset, dev, ino, clearend,
			(flags & MAP_SHARED) != 0, prefill, mayclosefd, adopted);
		if (result != OK)
			map_discard_unbacked_file_region(vr);
		else *retaddr = vr->vaddr + page_offset;
	}

	return result;
}

int do_vfs_mmap(message *m)
{
	vir_bytes v;
	struct vmproc *vmp;
	int r, n;
	u16_t clearend, flags = 0;

	/* It might be disabled */
	if(!enable_filemap) return ENXIO;

	clearend = m->m_vm_vfs_mmap.clearend;
	flags = m->m_vm_vfs_mmap.flags;

	if((r=vm_isokendpt(m->m_vm_vfs_mmap.who, &n)) != OK)
		panic("bad ep %d from vfs", m->m_vm_vfs_mmap.who);
	vmp = &vmproc[n];
#if defined(__x86_64__) && defined(__LP64__)
	/* Do not publish a file region into a sealed root before native
	 * page-fault dispatch and leaf ownership are available. */
	if (vmp->vm_pt.state == PT64_VM_SEALED) return ENOTSUP;
#endif

	return mmap_file(vmp, m->m_vm_vfs_mmap.fd, m->m_vm_vfs_mmap.offset,
		MAP_PRIVATE | MAP_FIXED,
		m->m_vm_vfs_mmap.ino, m->m_vm_vfs_mmap.dev,
		(u64_t) LONG_MAX * VM_PAGE_SIZE,
		m->m_vm_vfs_mmap.vaddr, m->m_vm_vfs_mmap.len, &v,
		clearend, flags, 0, NULL);
}

static void mmap_file_cont(struct vmproc *vmp, message *replymsg, void *cbarg,
	void *origmsg_v)
{
	message *origmsg = (message *) origmsg_v;
	message mmap_reply;
	int result;
	int writable = 0;
	int *handled = cbarg;
	vir_bytes v = (vir_bytes) MAP_FAILED;

	assert(vmp && handled);

	if(origmsg->m_mmap.prot & PROT_WRITE)
		writable = 1;

	if(replymsg->VMV_RESULT != OK) {
#if 0   /* Noisy diagnostic for mmap() by ld.so */
		printf("VM: VFS reply failed (%d)\n", replymsg->VMV_RESULT);
		sys_diagctl_stacktrace(vmp->vm_endpoint);
#endif
		result = replymsg->VMV_RESULT;
	} else {
		/* Finish mmap */
		result = mmap_file(vmp, replymsg->VMV_FD, origmsg->m_mmap.offset,
			origmsg->m_mmap.flags, 
			replymsg->VMV_INO, replymsg->VMV_DEV,
			(u64_t) replymsg->VMV_SIZE_PAGES*PAGE_SIZE,
			(vir_bytes) origmsg->m_mmap.addr,
			origmsg->m_mmap.len, &v, 0, writable, 1, handled);
		/* Deduplication or an allocation failure leaves the new
		 * duplicate with the FDLOOKUP queue for closing. */
	}

	/* Unblock requesting process. */
	memset(&mmap_reply, 0, sizeof(mmap_reply));
	mmap_reply.m_type = result;
	mmap_reply.m_mmap.retaddr = (void *) v;

	if(ipc_send(vmp->vm_endpoint, &mmap_reply) != OK)
		panic("VM: mmap_file_cont: ipc_send() failed");
}

/*===========================================================================*
 *				do_mmap			     		     *
 *===========================================================================*/
#if defined(__x86_64__) && defined(__LP64__)
/* Initial root-file-system services need ordinary eager anonymous pages.
 * Keep real common regions and backing pages; reserve a real unmapped
 * guard page on VFS MAP_FIXED. Other sealed root mappings remain explicit
 * unsupported operations until the general VM lifecycle is qualified. */
static int native_service_anon_mmap(struct vmproc *vmp, message *m)
{
    uint64_t len;
    vir_bytes addr=(vir_bytes)m->m_mmap.addr;
    if (!MINIX_AMD64_BOOT_ALLOC_SERVICE(m->m_source) ||
        vmp!=&vmproc[m->m_source] ||
        m->m_mmap.fd!=-1 || m->m_mmap.offset ||
        m->m_mmap.forwhom!=SELF ||
        !vm_checked_round_up(m->m_mmap.len, VM_PAGE_SIZE,
            1024*VM_PAGE_SIZE,&len))
        return ENOTSUP;
    struct vir_region *vr;
    if (m->m_mmap.prot==(PROT_READ|PROT_WRITE) &&
        !addr && (m->m_mmap.flags==(MAP_ANON|MAP_PRIVATE) ||
        (m->m_source==MFS_PROC_NR && m->m_mmap.flags==(MAP_ANON|MAP_PREALLOC)))) {
        vr=map_page_region(vmp,MINIX_AMD64_BOOT_ANON_BASE,
            MINIX_AMD64_BOOT_ANON_END,len,VR_ANON|VR_WRITABLE,
            MF_PREALLOC,&mem_type_anon);
        if (!vr) return ENOMEM;
    } else if (m->m_source==VFS_PROC_NR && m->m_mmap.prot==PROT_NONE &&
        m->m_mmap.flags==(MAP_ANON|MAP_PRIVATE|MAP_FIXED) &&
        len==VM_PAGE_SIZE && !(addr%VM_PAGE_SIZE) &&
        addr>=MINIX_AMD64_BOOT_ANON_BASE && addr<MINIX_AMD64_BOOT_ANON_END) {
        /* A guard replaces the first page of an existing private
         * mapping, never an unrelated region. */
        vr=map_lookup(vmp,addr,NULL);
        if (!vr || vr->vaddr!=addr || vr->length<=VM_PAGE_SIZE ||
            vr->flags!=(VR_ANON|VR_WRITABLE)) return EINVAL;
        int r=map_unmap_range(vmp,addr,len);
        if (r!=OK) return r;
        vr=map_page_region(vmp,addr,0,len,VR_ANON|VR_BOOT_GUARD,
            0,&mem_type_anon);
        if (!vr) return ENOMEM;
        if (pt_checkrange(&vmp->vm_pt,addr,len,0)!=EFAULT ||
            pt_checkrange(&vmp->vm_pt,addr+len,1,1)!=OK)
            return EFAULT;
    } else return ENOTSUP;
    m->m_mmap.retaddr=(void *)vr->vaddr;
    return OK;
}
/* Regular mmap(NULL, RW, PRIVATE|ANON) for the admitted native exec image.
 * Neither boot-service guard replacement nor third-party maps are enabled. */
static int
native_user_anon_mmap(struct vmproc *vmp, message *m)
{
    uint64_t len;
    if (!vm_native_user_anon_owner(vmp) || m->m_source!=vmp->vm_endpoint ||
        m->m_mmap.fd!=-1 || m->m_mmap.offset || m->m_mmap.forwhom!=SELF ||
        m->m_mmap.addr || m->m_mmap.prot!=(PROT_READ|PROT_WRITE) ||
        m->m_mmap.flags!=(MAP_ANON|MAP_PRIVATE)) return ENOTSUP;
    if (!m->m_mmap.len || !vm_checked_round_up(m->m_mmap.len, VM_PAGE_SIZE,
        1024*VM_PAGE_SIZE,&len)) return EINVAL;
    struct vir_region *vr=map_page_region(vmp,MINIX_AMD64_USER_ANON_BASE,
        MINIX_AMD64_USER_ANON_END,len,VR_ANON|VR_WRITABLE,
        MF_PREALLOC,&mem_type_anon);
    if (!vr) return ENOMEM;
    m->m_mmap.retaddr=(void *)vr->vaddr;
    return OK;
}
#if defined(MINIX_AMD64_NATIVE_FILE_MMAP_TRIAL)
static int native_user_file_mmap(struct vmproc *vmp,message *m)
{
    uint64_t len;
    int flags=m->m_mmap.flags,prot=m->m_mmap.prot;
    if (vmp->vm_slot<NR_BOOT_MODULES || !vm_native_user_anon_owner(vmp) ||
        m->m_source!=vmp->vm_endpoint || m->m_mmap.forwhom!=SELF ||
        m->m_mmap.addr || m->m_mmap.fd<0 ||
        (flags!=MAP_PRIVATE && flags!=MAP_SHARED) ||
        (prot!=PROT_READ && prot!=(PROT_READ|PROT_WRITE)) ||
        (flags==MAP_SHARED && (prot&PROT_WRITE))) return ENOTSUP;
    if (!m->m_mmap.len || m->m_mmap.offset<0 || m->m_mmap.offset%VM_PAGE_SIZE ||
        !vm_checked_round_up(m->m_mmap.len,VM_PAGE_SIZE,1024*VM_PAGE_SIZE,&len) ||
        (u64_t)m->m_mmap.offset>INT64_MAX ||
        len>(u64_t)INT64_MAX-m->m_mmap.offset) return EINVAL;
    if (!enable_filemap) return ENXIO;
    /* The existing FDLOOKUP path checks the original descriptor's read
     * access, owns the duplicate until adoption, and serializes callbacks. */
    int r=vfs_request(VMVFSREQ_FDLOOKUP,m->m_mmap.fd,vmp,0,0,
        mmap_file_cont,NULL,m,sizeof(*m));
    return r==OK ? SUSPEND : (r==EBUSY ? EBUSY : ENXIO);
}
#endif
#endif
int do_mmap(message *m)
{
	int r, n;
	struct vmproc *vmp;
	vir_bytes addr = (vir_bytes) m->m_mmap.addr;
	struct vir_region *vr = NULL;
	int execpriv = 0;
	size_t len = (vir_bytes) m->m_mmap.len;

	/* RS and VFS can do slightly more special mmap() things */
	if(m->m_source == VFS_PROC_NR || m->m_source == RS_PROC_NR)
		execpriv = 1;

	if(m->m_mmap.flags & MAP_THIRDPARTY) {
		if(!execpriv) return EPERM;
		if((r=vm_isokendpt(m->m_mmap.forwhom, &n)) != OK)
			return ESRCH;
	} else {
		/* regular mmap, i.e. for caller */
		if((r=vm_isokendpt(m->m_source, &n)) != OK) {
			panic("do_mmap: message from strange source: %d",
				m->m_source);
		}
	}

	vmp = &vmproc[n];
#if defined(__x86_64__) && defined(__LP64__)
	if (vmp->vm_pt.state==PT64_VM_SEALED) {
#if defined(MINIX_AMD64_NATIVE_FILE_MMAP_TRIAL)
		if (n>=NR_BOOT_MODULES && m->m_mmap.fd>=0 && !(m->m_mmap.flags&MAP_ANON))
			return native_user_file_mmap(vmp,m);
#endif
		return (n>=NR_BOOT_MODULES || n==INIT_PROC_NR) ? native_user_anon_mmap(vmp,m) :
		    native_service_anon_mmap(vmp,m);
	}
#endif

	/* "SUSv3 specifies that mmap() should fail if length is 0" */
	if(len <= 0) {
		return EINVAL;
	}

	if(m->m_mmap.fd == -1 || (m->m_mmap.flags & MAP_ANON)) {
		/* actual memory in some form */
		mem_type_t *mt = NULL;

		if(m->m_mmap.fd != -1) {
			printf("VM: mmap: fd %d, len 0x%zx\n", m->m_mmap.fd, len);
			return EINVAL;
		}

		/* Contiguous phys memory has to be preallocated. */
		if((m->m_mmap.flags & (MAP_CONTIG|MAP_PREALLOC)) == MAP_CONTIG) {
			return EINVAL;
		}

		if(m->m_mmap.flags & MAP_CONTIG) {
			mt = &mem_type_anon_contig;
		} else	mt = &mem_type_anon;

		if(!(vr = mmap_region(vmp, addr, m->m_mmap.flags, len,
			VR_WRITABLE | VR_ANON, mt, execpriv))) {
			return ENOMEM;
		}
	} else {
		uint64_t base, rounded;

		/* Reject invalid file ranges before requesting an FD from VFS. */
		if (m->m_mmap.offset < 0 ||
		    !vm_checked_page_range(m->m_mmap.offset % VM_PAGE_SIZE,
		    len, VM_PAGE_SIZE, (vir_bytes)-1, &base, &rounded))
			return EINVAL;

		/* File mapping might be disabled */
		if(!enable_filemap) return ENXIO;

		/* For files, we only can't accept writable MAP_SHARED
		 * mappings.
		 */
		if((m->m_mmap.flags & MAP_SHARED) && (m->m_mmap.prot & PROT_WRITE)) {
			return ENXIO;
		}

		int fd_result=vfs_request(VMVFSREQ_FDLOOKUP, m->m_mmap.fd, vmp, 0, 0,
			mmap_file_cont, NULL, m, sizeof(*m));
		if(fd_result != OK) {
			printf("VM: vfs_request for mmap failed\n");
			return fd_result==EBUSY?EBUSY:ENXIO;
		}

		/* request queued; don't reply. */
		return SUSPEND;
	}

	/* Return mapping, as seen from process. */
	m->m_mmap.retaddr = (void *) vr->vaddr;

	return OK;
}

/*===========================================================================*
 *				map_perm_check		     		     *
 *===========================================================================*/
static int map_perm_check(endpoint_t caller, endpoint_t target,
	phys_bytes physaddr, phys_bytes len)
{
	int r;

	/* TTY and memory are allowed to do anything.
	 * They have to be special cases as they have to be able to do
	 * anything; TTY even on behalf of anyone for the TIOCMAPMEM
	 * ioctl. MEM just for itself.
	 */
	if(caller == TTY_PROC_NR)
		return OK;
	if(caller == MEM_PROC_NR)
		return OK;

	/* Anyone else needs explicit permission from the kernel (ultimately
	 * set by PCI).
	 */
	r = sys_privquery_mem(target, physaddr, len);

	return r;
}

/* Direct physical mappings are not represented in the usual page
 * reference counts, and may not have faulted any pages in yet. A device
 * range must not be reserved while any such mapping overlaps it. */
int
vm_phys_direct_alias(uint64_t base, uint64_t bytes)
{
	for (int i = 0; i < VMP_NR; i++) {
		struct vmproc *vmp = &vmproc[i];
		region_iter iter;
		struct vir_region *vr;
		if (!(vmp->vm_flags & VMF_INUSE) && i != VMP_EXECTMP)
			continue;
		region_start_iter_least(&vmp->vm_regions_avl, &iter);
		while ((vr = region_get_iter(&iter))) {
			if (vr->flags & VR_DIRECT) {
				uint64_t other = vr->param.phys;
				/* Difference comparisons avoid overflowing end addresses. */
				if (vr->length && bytes &&
				    (other <= base ? base - other < vr->length :
				    other - base < bytes))
					return 1;
			}
			region_incr_iter(&iter);
		}
	}
	return 0;
}

/*===========================================================================*
 *				do_map_phys		     		     *
 *===========================================================================*/
int do_map_phys(message *m)
{
	int r, n;
	struct vmproc *vmp;
	endpoint_t target;
	struct vir_region *vr;
	vir_bytes len;
	phys_bytes startaddr;
	size_t offset;
	uint64_t rounded;

	target = m->m_lsys_vm_map_phys.ep;
	len = m->m_lsys_vm_map_phys.len;

	if (len <= 0) return EINVAL;

	if(target == SELF)
		target = m->m_source;

	if((r=vm_isokendpt(target, &n)) != OK)
		return EINVAL;

	startaddr = m->m_lsys_vm_map_phys.phaddr;
	offset = startaddr % VM_PAGE_SIZE;

	/* Check the inclusive physical end, then the aligned length before
	 * either the permission query or any narrowing arithmetic. The last
	 * physical page is valid; its exclusive end need not be representable. */
	if (len - 1 > (phys_bytes)-1 - startaddr ||
	    len > (vir_bytes)-1 - offset ||
	    !vm_checked_round_up((uint64_t)len + offset, VM_PAGE_SIZE,
	    (vir_bytes)-1, &rounded) ||
	    rounded - 1 > (phys_bytes)-1 - (startaddr - offset))
		return EINVAL;

	/* First check permission, then round range down/up. Caller can't
	 * help it if we can't map in lower than page granularity.
	 */
	if(map_perm_check(m->m_source, target, startaddr, len) != OK) {
		printf("VM: unauthorized mapping of 0x%lx by %d for %d\n",
			startaddr, m->m_source, target);
		return EPERM;
	}

	vmp = &vmproc[n];

	startaddr -= offset;
	len = (vir_bytes)rounded;
	/* Check the entire rounded mapping, not just the requested bytes. */
	if (vm_phys_device_overlap(startaddr, len))
		return EPERM;

	if(!(vr = map_page_region(vmp, VM_MMAPBASE, VM_MMAPTOP, len,
		VR_DIRECT | VR_WRITABLE, 0, &mem_type_directphys))) {
		return ENOMEM;
	}

	phys_setphys(vr, startaddr);

	m->m_lsys_vm_map_phys.reply = (void *) (vr->vaddr + offset);

	return OK;
}

/*===========================================================================*
 *				do_remap		     		     *
 *===========================================================================*/
int do_remap(message *m)
{
	int dn, sn;
	vir_bytes da, sa;
	size_t size;
	u32_t flags;
	struct vir_region *src_region, *vr;
	struct vmproc *dvmp, *svmp;
	int r;
	int readonly;

	if(m->m_type == VM_REMAP)
		readonly = 0;
	else if(m->m_type == VM_REMAP_RO)
		readonly = 1;
	else panic("do_remap: can't be");

	da = (vir_bytes) m->m_lsys_vm_vmremap.dest_addr;
	sa = (vir_bytes) m->m_lsys_vm_vmremap.src_addr;
	size = m->m_lsys_vm_vmremap.size;

	if (size <= 0) return EINVAL;

	if ((r = vm_isokendpt((endpoint_t) m->m_lsys_vm_vmremap.destination, &dn)) != OK)
		return EINVAL;
	if ((r = vm_isokendpt((endpoint_t) m->m_lsys_vm_vmremap.source, &sn)) != OK)
		return EINVAL;

	dvmp = &vmproc[dn];
	svmp = &vmproc[sn];

	if (!(src_region = map_lookup(svmp, sa, NULL)))
		return EINVAL;

	if(src_region->vaddr != sa) {
		printf("VM: do_remap: not start of region.\n");
		return EFAULT;
	}

	if (size % VM_PAGE_SIZE)  
		size += VM_PAGE_SIZE - size % VM_PAGE_SIZE;

	if(size != src_region->length) {
		printf("VM: do_remap: not size of region.\n");
		return EFAULT;
	}

	flags = VR_SHARED;
	if(!readonly)
		flags |= VR_WRITABLE;

	if(da)
		vr = map_page_region(dvmp, da, 0, size, flags, 0,
			&mem_type_shared);
	else
		vr = map_page_region(dvmp, VM_MMAPBASE, VM_MMAPTOP, size,
			flags, 0, &mem_type_shared);

	if(!vr) {
		printf("VM: re-map of shared area failed\n");
		return ENOMEM;
	}

	shared_setsource(vr, svmp->vm_endpoint, src_region);

	m->m_lsys_vm_vmremap.ret_addr = (void *) vr->vaddr;
	return OK;
}

/*===========================================================================*
 *				do_get_phys		     		     *
 *===========================================================================*/
int do_get_phys(message *m)
{
	int r, n;
	struct vmproc *vmp;
	endpoint_t target;
	phys_bytes ret;
	vir_bytes addr;

	target = m->m_lc_vm_getphys.endpt;
	addr = (vir_bytes) m->m_lc_vm_getphys.addr;

	if ((r = vm_isokendpt(target, &n)) != OK)
		return EINVAL;

	vmp = &vmproc[n];

	r = map_get_phys(vmp, addr, &ret);

	m->m_lc_vm_getphys.ret_addr = (void *) ret;
	return r;
}

/*===========================================================================*
 *				do_get_refcount		     		     *
 *===========================================================================*/
int do_get_refcount(message *m)
{
	int r, n;
	struct vmproc *vmp;
	endpoint_t target;
	u8_t cnt;
	vir_bytes addr;

	target = m->m_lsys_vm_getref.endpt;
	addr = (vir_bytes) m->m_lsys_vm_getref.addr;

	if ((r = vm_isokendpt(target, &n)) != OK)
		return EINVAL;

	vmp = &vmproc[n];

	r = map_get_ref(vmp, addr, &cnt);

	m->m_lsys_vm_getref.retc = cnt;
	return r;
}

/*===========================================================================*
 *                             munmap_vm_lin                                 *
 *===========================================================================*/
int munmap_vm_lin(vir_bytes addr, size_t len)
{
	if(addr % VM_PAGE_SIZE) {
		printf("munmap_vm_lin: offset not page aligned\n");
		return EFAULT;
	}

	if(len % VM_PAGE_SIZE) {
		printf("munmap_vm_lin: len not page aligned\n");
		return EFAULT;
	}

	if(pt_writemap(NULL, &vmproc[VM_PROC_NR].vm_pt, addr, MAP_NONE, len, 0,
		WMF_OVERWRITE | WMF_FREE) != OK) {
		printf("munmap_vm_lin: pt_writemap failed\n");
		return EFAULT;
	}

	return OK;
}

/*===========================================================================*
 *                              do_munmap                                    *
 *===========================================================================*/
int do_munmap(message *m)
{
        int r, n;
        struct vmproc *vmp;
	struct vir_region *vr;
        vir_bytes addr, len;
	uint64_t base, rounded;
	endpoint_t target = SELF;

	if(m->m_type == VM_UNMAP_PHYS) {
		target = m->m_lsys_vm_unmap_phys.ep;
	} else if(m->m_type == VM_SHM_UNMAP) {
		target = m->m_lc_vm_shm_unmap.forwhom;
	}

	if(target == SELF)
		target = m->m_source;

        if((r=vm_isokendpt(target, &n)) != OK) {
                panic("do_mmap: message from strange source: %d", m->m_source);
        }

        vmp = &vmproc[n];

	/* Decode the address BEFORE the VM-self path. Previously addr was
	 * uninitialized there, so libc's own unmap could select an unrelated
	 * region or use a random linear address. */
	if(m->m_type == VM_UNMAP_PHYS) {
		addr = (vir_bytes) m->m_lsys_vm_unmap_phys.vaddr;
	} else if(m->m_type == VM_SHM_UNMAP) {
		addr = (vir_bytes) m->m_lc_vm_shm_unmap.addr;
	} else addr = (vir_bytes) m->VMUM_ADDR;

	if(m->m_source == VM_PROC_NR) {
		/* Self-unmaps are asynchronous and must not allocate a split
		 * region recursively inside the VM allocator. */
		if (addr % VM_PAGE_SIZE ||
		    !vm_checked_page_range(addr, m->VMUM_LEN, VM_PAGE_SIZE,
		    (vir_bytes)-1, &base, &rounded)) {
			printf("VM: invalid self-unmap range\n");
			return SUSPEND;
		}
		len = (vir_bytes)rounded;
		if(!region_search_root(&vmp->vm_regions_avl)) {
			munmap_vm_lin(addr, len);
		}
		else if((vr = map_lookup(vmp, addr, NULL))) {
			vir_bytes offset = addr - vr->vaddr;
			/* The requested range must stay in this region and
			 * touch an edge; never discard an unrelated prefix. */
			if (len > vr->length - offset ||
			    (offset && len != vr->length - offset) ||
			    map_unmap_region(vmp, vr, offset, len) != OK)
				printf("VM: self map_unmap_region failed\n");
		}
		return SUSPEND;
	}

	if(addr % VM_PAGE_SIZE)
		return EFAULT;
#if defined(__x86_64__) && defined(__LP64__)
	if (vmp->vm_pt.state==PT64_VM_SEALED && (n>=NR_BOOT_MODULES || n==INIT_PROC_NR)) {
		if (m->m_type!=VM_MUNMAP || target!=m->m_source ||
		    !vm_native_user_anon_owner(vmp)) return ENOTSUP;
		if (!vm_checked_page_range(addr,m->VMUM_LEN,VM_PAGE_SIZE,
		    MINIX_AMD64_USER_ANON_END,&base,&rounded) ||
		    base!=addr || base<MINIX_AMD64_USER_ANON_BASE ||
		    rounded>1024*VM_PAGE_SIZE) return EINVAL;
		return map_unmap_range(vmp,addr,(vir_bytes)rounded);
	}
#endif

	if(m->m_type == VM_UNMAP_PHYS || m->m_type == VM_SHM_UNMAP) {
		struct vir_region *vr;
	        if(!(vr = map_lookup(vmp, addr, NULL))) {
			printf("VM: unmap: address 0x%lx not found in %d\n",
	                       addr, target);
			sys_diagctl_stacktrace(target);
	                return EFAULT;
		}
		/* These requests remove the complete mapping, not a byte
		 * range. An interior address plus vr->length would extend
		 * beyond this region and could unmap its neighbour. */
		if (addr != vr->vaddr)
			return EFAULT;
		len = vr->length;
	} else len = m->VMUM_LEN; /* map_unmap_range checks rounding. */

	return map_unmap_range(vmp, addr, len);
}


