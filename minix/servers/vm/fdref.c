
/* File that implements the 'fdref' data structure. It keeps track
 * of how many times a particular fd (per process) is referenced by
 * mmapped objects.
 *
 * This is used to
 *  - have many references to the same file, without needing an FD each
 *  - deciding when we have to close an FD (last reference disappears)
 *
 * Examples:
 *  - if a file-mmapped region is split, the refcount increases; there are
 *    now two regions referencing the same FD. We can't simply close the
 *    FD once either region is unmapped, as the pagefaults for the other
 *    would stop working. So we increase the refcount to that fd.
 *  - if a new file-maped region is requested, we might find out it's the
 *    same dev/inode the same process already has referenced. we could
 *    decide to close the new reference and use an existing one, so 
 *    references to the same file aren't fd-limited.
 *  - if a file-mapped region is copied, share its VM-owned file
 *    descriptor and retain the reference independently of either
 *    process. The final reference queues the reserved close.
 */

#include <assert.h>
#include <string.h>

#include <minix/hash.h>

#include "proto.h"
#include "vm.h"
#include "fdref.h"
#include "vmproc.h"
#include "glo.h"

static struct fdref *fdrefs;

void fdref_sanitycheck(void)
{
	region_iter v_iter;
	struct fdref *fr;
	static int prevopen = 0;
	int openfd = 0;

	for(fr = fdrefs; fr; fr = fr->next) {
		struct fdref *fr2;
		for(fr2 = fdrefs; fr2; fr2 = fr2->next) {
			if(fr == fr2) continue;
			if(fr->fd == fr2->fd) {
				printf("equal fd omg\n");
				util_stacktrace();
			}
			/* Distinct VM descriptors of the same inode are valid for
			 * separately adopted exec file references. The invariant
			 * here is unique ownership of each exact descriptor. */
		}
		openfd++;
	}

	for(fr = fdrefs; fr; fr = fr->next) {
		fr->counting = 0;
	}

	/* Retired images still own their file references until teardown.
	 * A local AVL root copy keeps the traversal metadata-only. */
	for(size_t i=0; i<vm_metadata_image_count(); i++) {
		const struct vmproc *image=vm_metadata_image_at(i);
		struct vir_region *vr;
		if (!image) continue;
		region_avl entries=image->vm_regions_avl;
		region_start_iter_least(&entries, &v_iter);
		while((vr = region_get_iter(&v_iter))) {
			if(vr->def_memtype == &mem_type_mappedfile && vr->param.file.inited) {
				vr->param.file.fdref->counting++;
			}
			region_incr_iter(&v_iter);
		}

	}

	for(fr = fdrefs; fr; fr = fr->next) {
		if(fr->counting != fr->refcount) {
			printf("counting %d != refcount %d\n",
				fr->counting, fr->refcount);
			util_stacktrace();
		}
	}

	if(prevopen != openfd && openfd > 100) {
		printf("%d open\n", openfd);
		prevopen = openfd;
	}
}

static struct fdref *fdref_new(ino_t ino, dev_t dev, int fd)
{
	struct fdref *nfdref;

	if(!SLABALLOC(nfdref)) return NULL;
	nfdref->close_request = vfs_close_reserve();
	if (!nfdref->close_request) {
		SLABFREE(nfdref);
		return NULL;
	}

	nfdref->fd = fd;
	nfdref->refcount = 0;
	nfdref->dev = dev;
	nfdref->ino = ino;
	nfdref->next = fdrefs;
	fdrefs = nfdref;

	return nfdref;
}

void fdref_ref(struct fdref *ref, struct vir_region *region)
{
	assert(ref);
	region->param.file.fdref = ref;
	ref->refcount++;
}

void fdref_deref(struct vir_region *region)
{
	struct fdref *ref = region->param.file.fdref;
	int fd;
	struct vfs_request_node *close_request;

	assert(ref);
	assert(ref->refcount > 0);

	fd = ref->fd;
	region->param.file.fdref = NULL;
	ref->refcount--;
	assert(ref->refcount >= 0);
	if(ref->refcount > 0) return;

	if(fdrefs == ref) fdrefs = ref->next;
	else {
		struct fdref *r;
		for(r = fdrefs; r->next != ref; r = r->next)
			;
		assert(r);
		assert(r->next == ref);
		r->next = ref->next;
	}

	/* This storage was allocated before any region could adopt
	 * the descriptor, so even final unmap during OOM can close it. */
	close_request = ref->close_request;
	assert(close_request);
	SLABFREE(ref);
	vfs_close_reserved(close_request, fd, region->parent->vm_endpoint);
}

struct fdref *fdref_dedup_or_new(ino_t ino, dev_t dev, int fd,
	int mayclose, int *adopted)
{
	struct fdref *fr, *reusable = NULL;

	assert(!mayclose || adopted);
	if (adopted) *adopted = 0;
	for(fr = fdrefs; fr; fr = fr->next) {
		if(ino == fr->ino && dev == fr->dev) {
			if(fd == fr->fd) {
				if (adopted) *adopted = 1;
				return fr;
			}
			/* Preserve the first inode match, but finish looking for
			 * the exact descriptor. Internally adopted exec mappings
			 * may retain distinct descriptors for the same file. */
			if (mayclose && !reusable) reusable = fr;
		}
	}
	/* A new FDLOOKUP duplicate is still owned by its request. Only
	 * after ruling out an already-owned exact FD may it be closed. */
	if (reusable) return reusable;

	fr = fdref_new(ino, dev, fd);
	if (fr && adopted) *adopted = 1;
	return fr;
}
