
/* This file implements the methods of memory-mapped files. */

#include <assert.h>

#include "proto.h"
#include "vm.h"
#include "region.h"
#include "glo.h"
#include "cache.h"

/* These functions are static so as to not pollute the
 * global namespace, and are accessed through their function
 * pointers.
 */

static void mappedfile_split(struct vmproc *vmp, struct vir_region *vr,
	struct vir_region *r1, struct vir_region *r2);
static int mappedfile_unreference(struct phys_region *pr);
static int mappedfile_pagefault(struct vmproc *vmp, struct vir_region *region, 
       struct phys_region *ph, int write, vfs_callback_t callback, void *state,
       int len, int *io);
static int mappedfile_sanitycheck(struct phys_region *pr, const char *file, int line);
static int mappedfile_writable(struct phys_region *pr);
static int mappedfile_copy(struct vir_region *vr, struct vir_region *newvr);
static void mappedfile_lowshrink(struct vir_region *vr, vir_bytes len);
static void mappedfile_highshrink(struct vir_region *vr, vir_bytes len);
static void mappedfile_delete(struct vir_region *region);
static int mappedfile_pt_flags(struct vir_region *vr);

struct mem_type mem_type_mappedfile = {
	.name = "file-mapped memory",
	.ev_unreference = mappedfile_unreference,
	.ev_pagefault = mappedfile_pagefault,
	.ev_sanitycheck = mappedfile_sanitycheck,
	.ev_copy = mappedfile_copy,
	.writable = mappedfile_writable,
	.ev_split = mappedfile_split,
	.ev_lowshrink = mappedfile_lowshrink,
	.ev_highshrink = mappedfile_highshrink,
	.ev_delete = mappedfile_delete,
	.pt_flags = mappedfile_pt_flags,
};

static int mappedfile_pt_flags(struct vir_region *vr){
#if defined(__arm__)
	return ARM_VM_PTE_CACHED;
#else
	return 0;
#endif
}

static int mappedfile_unreference(struct phys_region *pr)
{
	assert(pr->ph->refcount == 0);
	if(pr->ph->phys != MAP_NONE)
		free_mem(ABS2CLICK(pr->ph->phys), 1);
	return OK;
}

static int cow_block(struct vir_region *region,
	struct phys_region *ph, u16_t clearend)
{
	/* A private tail must be cleared before the new leaf is published. */
	return mem_cow(region, ph, MAP_NONE, MAP_NONE, clearend);
}

static int mappedfile_pagefault(struct vmproc *vmp, struct vir_region *region,
	struct phys_region *ph, int write, vfs_callback_t cb,
	void *state, int statelen, int *io)
{
	int procfd = region->param.file.fdref->fd;

	/* Shared file mappings are currently read-only. Only a private
	 * mapping may replace file backing with an anonymous COW page. */
	if (region->param.file.shared && write) return EACCES;

	assert(ph->ph->refcount > 0);
	assert(region->param.file.inited);
	assert(region->param.file.fdref);
	assert(region->param.file.fdref->dev != NO_DEV);

	/* Totally new block? Create it. */
	if(ph->ph->phys == MAP_NONE) {
		struct cached_page *cp;
		u64_t referenced_offset =
			region->param.file.offset + ph->offset;
		if(region->param.file.fdref->ino == VMC_NO_INODE) {
			cp = find_cached_page_bydev(region->param.file.fdref->dev,
				referenced_offset, VMC_NO_INODE, 0, 1);
		} else {
			cp = find_cached_page_byino(region->param.file.fdref->dev,
				region->param.file.fdref->ino, referenced_offset, 1);
		}
		/*
		 * Normally, a cache hit saves a round-trip to the file system
		 * to load the page.  However, if the page in the VM cache is
		 * marked for one-time use, then force a round-trip through the
		 * file system anyway, so that the FS can update the page by
		 * by readding it to the cache.  Thus, for one-time use pages,
		 * no caching is performed.  This approach is correct even in
		 * the light of concurrent requests and disappearing processes
		 * but relies on VM requests to VFS being fully serialized.
		 */
		if(cp && (!cb || !(cp->flags & VMSF_ONCE))) {
			pb_unreferenced(region, ph, 0);
			pb_link(ph, cp->page, ph->offset, region);

			/* The mapping reference now owns the frame independently.
			 * Drop a one-use cache entry before COW can allocate and
			 * evict cache records. Never retain cp across allocation. */
			if (cp->flags & VMSF_ONCE)
				rmcache(cp);

			if(roundup(ph->offset+region->param.file.clearend,
				VM_PAGE_SIZE) >= region->length)
				return cow_block(region, ph,
					region->param.file.clearend);
			if(write)
				return cow_block(region, ph, 0);

			return OK;
		}

		if(!cb) {
#if 0
			printf("VM: mem_file: no callback, returning EFAULT\n");
			sys_diagctl_stacktrace(vmp->vm_endpoint);
#endif
			return EFAULT;
		}

                int r=vfs_request(VMVFSREQ_FDIO, procfd, vmp, referenced_offset,
			VM_PAGE_SIZE, cb, NULL, state, statelen);
		if(r != OK) {
			printf("VM: mappedfile_pagefault: vfs_request failed\n");
			return r==EBUSY?EBUSY:ENOMEM;
		}
		*io = 1;
		return SUSPEND;
	}

	if(!write) {
#if 0
		printf("mappedfile_pagefault: nonwrite fault?\n");
#endif
		return OK;
	}

	return cow_block(region, ph, 0);
}

static int mappedfile_sanitycheck(struct phys_region *pr, const char *file, int line)
{
	MYASSERT(usedpages_add(pr->ph->phys, VM_PAGE_SIZE) == OK);
	return OK;
}

static int mappedfile_writable(struct phys_region *pr)
{
	/* We are never writable. */
	return 0;
}

int mappedfile_copy(struct vir_region *vr, struct vir_region *newvr)
{
	assert(vr->param.file.inited);
	/* Inherit the exact open file description, not another lookup. */
	assert(!newvr->param.file.inited);
	newvr->param.file = vr->param.file;
	fdref_ref(vr->param.file.fdref, newvr);

	return OK;
}

int mappedfile_setfile(struct vir_region *region, int fd, u64_t offset,
	dev_t dev, ino_t ino, u16_t clearend, int shared, int prefill,
	int mayclosefd, int *adopted)
{
	vir_bytes vaddr;
	struct fdref *newref;

	if (dev == NO_DEV) return EINVAL;
	/* No writeback or shared executable-tail COW is implemented here. */
	if (shared && (clearend || (region->flags & VR_WRITABLE)))
		return ENXIO;
	newref = fdref_dedup_or_new(ino, dev, fd, mayclosefd, adopted);
	if (!newref) return ENOMEM;
	assert(!region->param.file.inited);
	assert(dev != NO_DEV);
	fdref_ref(newref, region);
	region->param.file.offset = offset;
	region->param.file.clearend = clearend;
	region->param.file.shared = shared != 0;
	region->param.file.inited = 1;

	if(!prefill) return OK;

	for(vaddr = 0; vaddr < region->length; vaddr+=VM_PAGE_SIZE) {
		struct cached_page *cp = NULL;
		struct phys_region *pr;
		struct phys_block *placeholder;
		u64_t referenced_offset = offset + vaddr;

		if(roundup(vaddr+region->param.file.clearend,
			VM_PAGE_SIZE) >= region->length) {
			break;
		}

		/* First lookup is only a hint: avoid allocating for a miss.
		 * Slab allocation may itself evict the cache-only hit. */
		cp = ino == VMC_NO_INODE ?
		    find_cached_page_bydev(dev, referenced_offset, VMC_NO_INODE, 0, 0) :
		    find_cached_page_byino(dev, ino, referenced_offset, 0);
		if (!cp || (cp->flags & VMSF_ONCE)) continue;

		if (!(placeholder = pb_new(MAP_NONE))) break;
		if (!(pr = pb_reference(placeholder, vaddr, region,
		    &mem_type_mappedfile))) {
			pb_free(placeholder);
			break;
		}

		/* Look up the exact backing again after both allocations.
		 * A once-only page must be obtained from the FS on fault. */
		cp = ino == VMC_NO_INODE ?
		    find_cached_page_bydev(dev, referenced_offset, VMC_NO_INODE, 0, 1) :
		    find_cached_page_byino(dev, ino, referenced_offset, 1);
		if (!cp || (cp->flags & VMSF_ONCE)) {
			pb_unreferenced(region, pr, 1);
			SLABFREE(pr);
			continue;
		}
		pb_unreferenced(region, pr, 0);
		pb_link(pr, cp->page, vaddr, region);
		if(map_ph_writept(region->parent, region, pr) != OK) {
			/* No successful cache leaf was published. Drop the reference;
			 * a subsequent genuine fault may retry. */
			pb_unreferenced(region, pr, 1);
			SLABFREE(pr);
			printf("mappedfile_setfile: map_ph_writept failed\n");
			break;
		}
	}

	return OK;
}

static void mappedfile_split(struct vmproc *vmp, struct vir_region *vr,
	struct vir_region *r1, struct vir_region *r2)
{
	(void)vmp;
	assert(!r1->param.file.inited);
	assert(!r2->param.file.inited);
	assert(vr->param.file.inited);
	assert(r1->length + r2->length == vr->length);
	assert(vr->def_memtype == &mem_type_mappedfile);
	assert(r1->def_memtype == &mem_type_mappedfile);
	assert(r2->def_memtype == &mem_type_mappedfile);

	r1->param.file = vr->param.file;
	r2->param.file = vr->param.file;

	fdref_ref(vr->param.file.fdref, r1);
	fdref_ref(vr->param.file.fdref, r2);

	r1->param.file.clearend = 0;
	r2->param.file.offset += r1->length;

	assert(r1->param.file.inited);
	assert(r2->param.file.inited);
}

static void mappedfile_lowshrink(struct vir_region *vr, vir_bytes len)
{
	assert(vr->param.file.inited);
	vr->param.file.offset += len;
}

/* The private executable tail belongs to the original last page. Removing
 * a page-aligned suffix removes that tail, rather than moving its zeroing
 * instruction to an earlier file page. */
static void mappedfile_highshrink(struct vir_region *vr, vir_bytes len)
{
	assert(vr->param.file.inited);
	assert(len && len < vr->length && !(len % VM_PAGE_SIZE));
	vr->param.file.clearend = 0;
}

static void mappedfile_delete(struct vir_region *region)
{
	assert(region->def_memtype == &mem_type_mappedfile);
	assert(region->param.file.inited);
	assert(region->param.file.fdref);
	fdref_deref(region);
	region->param.file.inited = 0;
}
