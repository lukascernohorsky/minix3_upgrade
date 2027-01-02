
/* This file implements the disk cache.
 *
 * If they exist anywhere, cached pages are always in a private
 * VM datastructure.
 *
 * They might also be any combination of:
 *    - be mapped in by a filesystem for reading/writing by it
 *    - be mapped in by a process as the result of an mmap call (future)
 *
 * This file manages the datastructure of all cache blocks, and
 * mapping them in and out of filesystems.
 */

#include <assert.h>
#include <string.h>

#include <minix/hash.h>

#include <machine/vmparam.h>

#include "proto.h"
#include "vm.h"
#include "region.h"
#include "glo.h"
#include "cache.h"

static int cache_reference(struct phys_region *pr, struct phys_region *pr2);
static int cache_unreference(struct phys_region *pr);
static int cache_sanitycheck(struct phys_region *pr, const char *file, int line);
static int cache_writable(struct phys_region *pr);
static int cache_resize(struct vmproc *vmp, struct vir_region *vr, vir_bytes l);
static void cache_lowshrink(struct vir_region *vr, vir_bytes len);
static int cache_pagefault(struct vmproc *vmp, struct vir_region *region, 
        struct phys_region *ph, int write, vfs_callback_t cb, void *state,
	int len, int *io);
static int cache_pt_flags(struct vir_region *vr);

struct mem_type mem_type_cache = {
	.name = "cache memory",
	.ev_reference = cache_reference,
	.ev_unreference = cache_unreference,
	.ev_resize = cache_resize,
	.ev_lowshrink = cache_lowshrink,
	.ev_sanitycheck = cache_sanitycheck,
	.ev_pagefault = cache_pagefault,
	.writable = cache_writable,
	.pt_flags = cache_pt_flags,
};

static int cache_pt_flags(struct vir_region *vr){
#if defined(__arm__)
	return ARM_VM_PTE_CACHED;
#else
	return 0;
#endif
}


static int cache_reference(struct phys_region *pr, struct phys_region *pr2)
{
	return OK;
}

static int cache_unreference(struct phys_region *pr)
{
	return mem_type_anon.ev_unreference(pr);
}

static int cache_sanitycheck(struct phys_region *pr, const char *file, int line)
{
	MYASSERT(usedpages_add(pr->ph->phys, VM_PAGE_SIZE) == OK);
	return OK;
}

static int cache_writable(struct phys_region *pr)
{
	/* Cache blocks are at the moment only used by filesystems so always writable. */
	assert(pr->ph->refcount > 0);
	return pr->ph->phys != MAP_NONE;
}

static int cache_resize(struct vmproc *vmp, struct vir_region *vr, vir_bytes l)
{
	printf("VM: cannot resize cache blocks.\n");
	return ENOMEM;
}

static void cache_lowshrink(struct vir_region *vr, vir_bytes len)
{
        (void)vr;
        (void)len;
}

#if defined(__x86_64__) && defined(__LP64__)
/* The native kernel tracks the MFS cache owner independently from
 * the single live RW/NX frame mapping. The first pin must come from
 * the actual MFS region, not a physical address supplied by VFS. */
static int native_mfs_cache_pin(struct vmproc *caller, vir_bytes va,
    struct phys_block *pb)
{
    message m;
    if (caller!=&vmproc[MFS_PROC_NR] || !pb || (pb->flags&PBF_NATIVE_CACHE))
        return EINVAL;
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=caller->vm_endpoint;
    m.SVMCTL_PARAM=VMCTL_AMD64_PIN_MFS_CACHE;
    m.SVMCTL_PTROOT_V=(void *)va;
    m.SVMCTL_PTROOT=pb->phys;
    int r=_kernel_call(SYS_VMCTL,&m);
    if (r==OK) pb->flags|=PBF_NATIVE_CACHE;
    return r;
}

void vm_native_mfs_cache_unpin(struct phys_block *pb)
{
    message m;
    assert(pb && (pb->flags&PBF_NATIVE_CACHE) && pb->phys!=MAP_NONE);
    memset(&m,0,sizeof(m));
    m.SVMCTL_WHO=SELF;
    m.SVMCTL_PARAM=VMCTL_AMD64_UNPIN_MFS_CACHE;
    m.SVMCTL_PTROOT=pb->phys;
    if (_kernel_call(SYS_VMCTL,&m)!=OK)
        panic("VM: native cache pin retirement failed");
    pb->flags&=~PBF_NATIVE_CACHE;
}

/* A cache-only page (no live mappings) can be returned to MFS without
 * creating a second physical alias. Shared user leaves remain guarded. */
static int native_mfs_cache_reusable(const struct cached_page *hb)
{
	return hb && !(hb->flags & VMSF_ONCE) && hb->page &&
	    pb_cache_only(hb->page) && (hb->page->flags&PBF_NATIVE_CACHE) &&
	    hb->page->phys != MAP_NONE;
}
/* Only the exact canonical inode/offset may recover the writer while
 * existing live ordinary file readers retain their RO backing. A
 * device-only NO_READ probe cannot authorize this transition. */
static int native_mfs_cache_reattachable(const struct cached_page *hb,
    ino_t ino, u64_t ino_off)
{
    if (!hb || !hb->page || (hb->flags&VMSF_ONCE) ||
        ino==VMC_NO_INODE || hb->ino!=ino || hb->ino_offset!=ino_off ||
        !hb->page->phys || hb->page->phys==MAP_NONE ||
        (hb->page->flags&(PBF_INCACHE|PBF_NATIVE_CACHE))!=
            (PBF_INCACHE|PBF_NATIVE_CACHE)) return 0;
    const struct phys_block *pb=hb->page;
    u32_t readers=0;
    for (const struct phys_region *pr=pb->firstregion;pr;pr=pr->next_ph_list) {
        const struct vir_region *vr=pr->parent;
        if (readers>=pb->refcount || pr->ph!=pb ||
            pr->memtype!=&mem_type_mappedfile || !vr ||
            vr->def_memtype!=&mem_type_mappedfile || vr->flags ||
            !vr->param.file.inited || !vr->param.file.fdref ||
            vr->param.file.clearend ||
            vr->param.file.fdref->dev!=hb->dev ||
            vr->param.file.fdref->ino!=ino ||
            pr->offset>=vr->length || pr->offset%VM_PAGE_SIZE ||
            vr->param.file.offset>INT64_MAX ||
            pr->offset>(u64_t)INT64_MAX-vr->param.file.offset ||
            vr->param.file.offset+pr->offset!=ino_off)
            return 0;
        const struct vmproc *vmp=vr->parent;
        if (!vmp || vmp->vm_slot<NR_BOOT_MODULES || vmp->vm_slot>=NR_PROCS ||
            vmp!=&vmproc[vmp->vm_slot] || vmp->vm_boot ||
            !(vmp->vm_flags&VMF_INUSE) || (vmp->vm_flags&VMF_EXITING) ||
            vmp->vm_pt.state!=PT64_VM_SEALED)
            return 0;
        ++readers;
    }
    return readers && pb_mapping_refs_match(pb,readers);
}
#endif

int
do_mapcache(message *msg)
{
	dev_t dev = msg->m_vmmcp.dev;
	uint64_t dev_off = msg->m_vmmcp.dev_offset;
	off_t ino_off = msg->m_vmmcp.ino_offset;
	int n;
	phys_bytes bytes = (phys_bytes)msg->m_vmmcp.pages * VM_PAGE_SIZE;
	phys_bytes alloc_bytes;
	vir_bytes minv = VM_MMAPBASE, maxv = VM_MMAPTOP;
	struct vir_region *vr;
	struct vmproc *caller;
#if defined(__x86_64__) && defined(__LP64__)
	int native_mfs = 0;
#endif
	vir_bytes offset;
	int io = 0;

	if(dev_off % PAGE_SIZE || ino_off % PAGE_SIZE) {
		printf("VM: unaligned cache operation\n");
		return EFAULT;
	}

	if(vm_isokendpt(msg->m_source, &n) != OK) panic("bogus source");
	caller = &vmproc[n];

	if(bytes < VM_PAGE_SIZE) return EINVAL;
#if defined(__x86_64__) && defined(__LP64__)
	if (caller->vm_pt.state == PT64_VM_SEALED) {
		/* Do not allocate an unreachable common mmap-region in a
		 * sealed root. Only ordinary root MFS's bounded cache arena
		 * can reuse a frame which VM's cache alone references. Keep
		 * the arena limit in widened page units: the wire page count
		 * is currently eight bits in both IPC profiles. */
		if (caller != &vmproc[MFS_PROC_NR] ||
		    msg->m_source != MFS_PROC_NR ||
		    !msg->m_vmmcp.pages || bytes/VM_PAGE_SIZE > 1024 ||
		    bytes/VM_PAGE_SIZE != msg->m_vmmcp.pages)
			return ENOTSUP;
		native_mfs = 1;
		minv = MINIX_AMD64_BOOT_ANON_BASE;
		maxv = MINIX_AMD64_BOOT_ANON_END;
	}
#endif

	alloc_bytes = bytes;
#ifdef _MINIX_MAGIC
	/* Make sure there is a 1-page hole available before the region,
	 * in case instrumentation needs to allocate in-band metadata later.
	 * This does effectively halve the usable part of the caller's address
	 * space, though, so only do this if we are instrumenting at all.
	 * Also make sure it falls within the mmap range, so that it is
	 * transferred upon live update.  This again cuts the usable part of
	 * the address space for caching purposes in half.
	 */
	alloc_bytes += VM_PAGE_SIZE;
#endif
	if (!(vr = map_page_region(caller, minv, maxv,
	    alloc_bytes, VR_ANON | VR_WRITABLE, 0, &mem_type_cache))) {
		printf("VM: map_page_region failed\n");
		return ENOMEM;
	}
#ifdef _MINIX_MAGIC
	map_unmap_region(caller, vr, 0, VM_PAGE_SIZE);
#endif

	assert(vr->length == bytes);

	for(offset = 0; offset < bytes; offset += VM_PAGE_SIZE) {
		struct cached_page *hb;
		struct phys_block *placeholder;

		assert(vr->length == bytes);
		assert(offset < vr->length);

		/* A slab allocation can reclaim cache-only blocks. Reserve
		 * the owning metadata before borrowing the cache pointer. */
		placeholder = pb_new(MAP_NONE);
		if (!placeholder) goto nomem;
		if (!pb_reference(placeholder, offset, vr, &mem_type_cache)) {
			pb_free(placeholder);
			goto nomem;
		}

#if defined(__x86_64__) && defined(__LP64__)
		int retained_reader=0;
		if (native_mfs) {
			hb=find_cached_page_bydev(dev,dev_off+offset,VMC_NO_INODE,0,0);
			/* A retained canonical reader block is not a cache miss.
			 * Reattach only the exact existing inode/offset; otherwise
			 * preserve the canonical record and report a retry. */
			if (hb && cache_has_file_refs(hb)) {
				if (!native_mfs_cache_reattachable(hb,msg->m_vmmcp.ino,
				    ino_off+offset)) {
					if (map_unmap_region(caller,vr,0,bytes)!=OK)
						panic("VM: retained cache rollback");
					return EBUSY;
				}
				retained_reader=1;
				cache_lru_touch(hb);
			} else if (hb && native_mfs_cache_reusable(hb))
				hb=find_cached_page_bydev(dev,dev_off+offset,
				    msg->m_vmmcp.ino,ino_off+offset,1);
			else hb=NULL;
		} else
#endif
			hb=find_cached_page_bydev(dev,dev_off+offset,
			    msg->m_vmmcp.ino,ino_off+offset,1);
		if (!hb || (hb->flags & VMSF_ONCE)) {
			if (map_unmap_region(caller, vr, 0, bytes) != OK)
				panic("VM: cache miss region rollback");
			return ENOENT;
		}

		assert(!vr->param.pb_cache);
		vr->param.pb_cache = hb->page;

		assert(vr->length == bytes);
		assert(offset < vr->length);

		if(map_pf(caller, vr, offset, 1, NULL, NULL, 0, &io) != OK) {
			if (map_unmap_region(caller, vr, 0, bytes) != OK)
				panic("VM: cache page publication rollback");
#if defined(__x86_64__) && defined(__LP64__)
			/* A failed reattachment cannot turn into a fresh buffer. */
			if (retained_reader) return EBUSY;
#endif
			printf("VM: map_pf failed\n");
			return ENOMEM;
		}
		assert(!vr->param.pb_cache);
	}

	memset(msg, 0, sizeof(*msg));

	msg->m_vmmcp_reply.addr = (void *) vr->vaddr;
 
 	assert(vr);

#if CACHE_SANITY
	cache_sanitycheck_internal();
#endif

	return OK;

nomem:
	if (map_unmap_region(caller, vr, 0, bytes) != OK)
		panic("VM: cache metadata rollback");
	return ENOMEM;
}

static int cache_pagefault(struct vmproc *vmp, struct vir_region *region, 
        struct phys_region *ph, int write, vfs_callback_t cb,
	void *state, int len, int *io)
{
	vir_bytes offset = ph->offset;
	assert(ph->ph->phys == MAP_NONE);
	assert(region->param.pb_cache);
	pb_unreferenced(region, ph, 0);
	pb_link(ph, region->param.pb_cache, offset, region);
	region->param.pb_cache = NULL;

	return OK;
}

int
do_setcache(message *msg)
{
	int r;
	dev_t dev = msg->m_vmmcp.dev;
	uint64_t dev_off = msg->m_vmmcp.dev_offset;
	off_t ino_off = msg->m_vmmcp.ino_offset;
	int flags = msg->m_vmmcp.flags;
	int n;
	struct vmproc *caller;
	phys_bytes offset;
	phys_bytes bytes = (phys_bytes)msg->m_vmmcp.pages * VM_PAGE_SIZE;

	if(bytes < VM_PAGE_SIZE) return EINVAL;

	if(dev_off % PAGE_SIZE || ino_off % PAGE_SIZE) {
		printf("VM: unaligned cache operation\n");
		return EFAULT;
	}

	if(vm_isokendpt(msg->m_source, &n) != OK) panic("bogus source");
	caller = &vmproc[n];

	for(offset = 0; offset < bytes; offset += VM_PAGE_SIZE) {
		struct vir_region *region;
		struct phys_region *phys_region = NULL;
		vir_bytes v = (vir_bytes) msg->m_vmmcp.block + offset;
                struct cached_page *hb;

		if(!(region = map_lookup(caller, v, &phys_region))) {
			printf("VM: error: no reasonable memory region given (offset 0x%lx, 0x%lx)\n", offset, v);
			return EFAULT;
		}

		if(!phys_region) {
			printf("VM: error: no available memory region given\n");
			return EFAULT;
		}

#if defined(__x86_64__) && defined(__LP64__)
		int native_mfs=caller==&vmproc[MFS_PROC_NR] &&
		    caller->vm_pt.state==PT64_VM_SEALED;
		int deferred_replace=0;
		/* Do not relabel or touch a different canonical block before
		 * the candidate has been validated and published. */
		if (native_mfs)
			hb=find_cached_page_bydev(dev,dev_off+offset,VMC_NO_INODE,0,0);
		else
#endif
			hb=find_cached_page_bydev(dev,dev_off+offset,
			    msg->m_vmmcp.ino,ino_off+offset,1);
		if (hb) {
#if defined(__x86_64__) && defined(__LP64__)
			/* A same-buffer publication may keep its identity with live
			 * readers, but must not repurpose that backing underneath them. */
			if (native_mfs && hb->page==phys_region->ph &&
			    cache_has_file_refs(hb) &&
			    ((hb->flags & VMSF_ONCE) ||
			     (msg->m_vmmcp.ino!=VMC_NO_INODE &&
			      (hb->ino!=msg->m_vmmcp.ino ||
			       hb->ino_offset!=ino_off+offset))))
				return EBUSY;
#endif
			if (hb->page!=phys_region->ph || (hb->flags & VMSF_ONCE)) {
#if defined(__x86_64__) && defined(__LP64__)
				if (native_mfs && hb->page!=phys_region->ph)
					deferred_replace=1;
				else
#endif
					rmcache(hb);
			} else {
				/* The same published buffer can update its identity. */
#if defined(__x86_64__) && defined(__LP64__)
				if (native_mfs)
					(void)find_cached_page_bydev(dev,dev_off+offset,
					    msg->m_vmmcp.ino,ino_off+offset,1);
#endif
				continue;
			}
		}

		if(phys_region->memtype != &mem_type_anon &&
			phys_region->memtype != &mem_type_anon_contig &&
			phys_region->memtype != &mem_type_cache) {
			printf("VM: error: no reasonable memory type\n");
			return EFAULT;
		}

		if(phys_region->ph->refcount != 1) {
			printf("VM: error: no reasonable refcount\n");
			return EFAULT;
		}

		mem_type_t *previous_type=phys_region->memtype;
#if defined(__x86_64__) && defined(__LP64__)
		int pinned=0;
		if (native_mfs) {
			if (!pb_exclusive_mapping(phys_region)) return EFAULT;
			r=native_mfs_cache_pin(caller,v,phys_region->ph);
			if (r!=OK) return r;
			pinned=1;
		}
#endif
		phys_region->memtype = &mem_type_cache;

#if defined(__x86_64__) && defined(__LP64__)
		if (deferred_replace)
			r=replacecache(dev,dev_off+offset,msg->m_vmmcp.ino,
			    ino_off+offset,flags,phys_region->ph);
		else
#endif
			r=addcache(dev,dev_off+offset,msg->m_vmmcp.ino,
			    ino_off+offset,flags,phys_region->ph);
		if (r!=OK) {
#if defined(__x86_64__) && defined(__LP64__)
			if (pinned) vm_native_mfs_cache_unpin(phys_region->ph);
#endif
			phys_region->memtype=previous_type;
			printf("VM: addcache failed\n");
			return r;
		}
	}

#if CACHE_SANITY
	cache_sanitycheck_internal();
#endif

	return OK;
}

/*
 * Forget all pages associated to a particular block in the cache.
 */
int
do_forgetcache(message *msg)
{
	struct cached_page *hb;
	dev_t dev;
	uint64_t dev_off;
	phys_bytes bytes, offset;

	dev = msg->m_vmmcp.dev;
	dev_off = msg->m_vmmcp.dev_offset;
	bytes = msg->m_vmmcp.pages * VM_PAGE_SIZE;

	if (bytes < VM_PAGE_SIZE)
		return EINVAL;

	if (dev_off % PAGE_SIZE) {
		printf("VM: unaligned cache operation\n");
		return EFAULT;
	}

	for (offset = 0; offset < bytes; offset += VM_PAGE_SIZE) {
		if ((hb = find_cached_page_bydev(dev, dev_off + offset,
		    VMC_NO_INODE, 0 /*ino_off*/, 0 /*touchlru*/)) != NULL)
			rmcache(hb);
	}

	return OK;
}

/*
 * A file system wants to invalidate all pages belonging to a certain device.
 */
int
do_clearcache(message *msg)
{
	dev_t dev;

	dev = msg->m_vmmcp.dev;

	clear_cache_bydev(dev);

	return OK;
}
