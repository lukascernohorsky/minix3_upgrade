
#define	_SYSTEM 1

#include <minix/com.h>
#include <minix/callnr.h>
#include <minix/type.h>
#include <minix/config.h>
#include <minix/const.h>
#include <minix/sysutil.h>
#include <minix/syslib.h>
#include <minix/debug.h>
#include <minix/bitmap.h>
#include <minix/hash.h>

#include <sys/mman.h>

#include <limits.h>
#include <string.h>
#include <errno.h>
#include <assert.h>
#include <stdint.h>
#include <sys/param.h>

#include "vm.h"
#include "proto.h"
#include "util.h"
#include "glo.h"
#include "region.h"
#include "sanitycheck.h"
#include "memlist.h"

struct	phys_block *pb_new(phys_bytes phys)
{
	struct phys_block *newpb;

	if(!SLABALLOC(newpb)) {
		printf("vm: pb_new: couldn't allocate phys block\n");
		return NULL;
	}

	if(phys != MAP_NONE)
		assert(!(phys % VM_PAGE_SIZE));
	
USE(newpb,
	newpb->phys = phys;
	newpb->refcount = 0;
	newpb->firstregion = NULL;
	newpb->flags = 0;
	);

	return newpb;
}

void pb_free(struct phys_block *pb)
{
	if(pb->phys != MAP_NONE)
		free_mem(ABS2CLICK(pb->phys), 1);
	SLABFREE(pb);
}

void pb_link(struct phys_region *newphysr, struct phys_block *newpb,
	vir_bytes offset, struct vir_region *parent)
{
	if (newpb->refcount == UINT32_MAX)
		panic("VM: physical block reference count exhausted");
USE(newphysr,
	newphysr->offset = offset;
	newphysr->ph = newpb;
	newphysr->parent = parent;
	newphysr->next_ph_list = newpb->firstregion;
	newpb->firstregion = newphysr;);
	newpb->refcount++;
}

struct	phys_region *pb_reference(struct phys_block *newpb,
	vir_bytes offset, struct vir_region *region, mem_type_t *memtype)
{
	struct phys_region *newphysr;

	if(!SLABALLOC(newphysr)) {
	printf("vm: pb_reference: couldn't allocate phys region\n");
	return NULL;
	}

	newphysr->memtype = memtype;

	/* New physical region. */
	pb_link(newphysr, newpb, offset, region);

	physblock_set(region, offset, newphysr);

	return newphysr;
}

/*===========================================================================*
 *				pb_unreferenced				     *
 *===========================================================================*/
void pb_unreferenced(struct vir_region *region, struct phys_region *pr, int rm)
{
	struct phys_block *pb;

	pb = pr->ph;
	assert(pb->refcount > 0);
	USE(pb, pb->refcount--;);
/*	assert(pb->refcount >= 0); */ /* always true */

	if(pb->firstregion == pr) {
		USE(pb, pb->firstregion = pr->next_ph_list;);
	} else {
		struct phys_region *others;

		for(others = pb->firstregion; others;
			others = others->next_ph_list) {
			assert(others->ph == pb);
			if(others->next_ph_list == pr) {
				USE(others, others->next_ph_list = pr->next_ph_list;);
				break;
			}
		}

		assert(others); /* Otherwise, wasn't on the list. */
	}

	if(pb->refcount == 0) {
		assert(!pb->firstregion);
		int r;
		if((r = pr->memtype->ev_unreference(pr)) != OK)
			panic("unref failed, %d", r);

		SLABFREE(pb);
	}

	pr->ph = NULL;

	if(rm) physblock_set(region, pr->offset, NULL);
}

/* Copy and initialize an independent candidate. Publish its single leaf
 * before dropping the predecessor's region reference: allocation, copy,
 * tail clear and table failures must leave the previous leaf and owner
 * intact. An unpublished candidate is never on a region or cache list. */
int mem_cow(struct vir_region *region,
        struct phys_region *ph, phys_bytes new_page_cl, phys_bytes new_page,
        unsigned clearend)
{
        struct phys_block *pb;
        struct phys_region *staged;
        int r;

        assert(ph->ph->phys != MAP_NONE);
        assert(clearend < VM_PAGE_SIZE);

        if(new_page == MAP_NONE) {
                u32_t allocflags;
                allocflags = vrallocflags(region->flags);

                if((new_page_cl = alloc_mem(1, allocflags)) == NO_MEM)
                        return ENOMEM;

                new_page = CLICK2ABS(new_page_cl);
        }

#if defined(__x86_64__) && defined(__LP64__) && defined(MINIX_AMD64_NATIVE_FILE_MMAP_TRIAL)
        /* Native physical-to-physical copy is deliberately not a general
         * VM service. For a live file COW leaf the existing exact kernel
         * COW operation copies the confirmed source into the candidate
         * before committing the new ownership. No uninitialized leaf may
         * be admitted through the ordinary private-map fallback. */
        int native_cow=region->parent->vm_pt.state==PT64_VM_SEALED &&
            region->def_memtype==&mem_type_mappedfile &&
            ph->memtype==&mem_type_mappedfile && !region->param.file.shared &&
            !clearend && pt_checkrange(&region->parent->vm_pt,
                region->vaddr+ph->offset,VM_PAGE_SIZE,0)==OK;
        if (!native_cow)
#endif
        {
                r = sys_abscopy(ph->ph->phys, new_page, VM_PAGE_SIZE);
                if (r != OK) goto release;
        }
        if (clearend) {
                r = sys_memset(NONE, 0, new_page+VM_PAGE_SIZE-clearend,
                    clearend);
                if (r != OK) goto release;
        }

        if(!(pb = pb_new(new_page))) {
                r = ENOMEM;
                goto release;
        }

        /* map_ph_writept derives permissions from the candidate reference.
         * The real region and predecessor still own the old leaf until
         * a successful return. For one page the page-table writers either
         * install the leaf or return an error before changing that leaf. */
        if (!SLABALLOC(staged)) {
                pb_free(pb);
                return ENOMEM;
        }
        USE(staged,
                *staged = *ph;
                staged->ph = pb;
                staged->memtype = &mem_type_anon;
                staged->next_ph_list = NULL;
        );
        USE(pb,
                pb->refcount = 1;
                pb->firstregion = staged;
        );
        r = map_ph_writept(region->parent, region, staged);
        USE(pb,
                pb->refcount = 0;
                pb->firstregion = NULL;
        );
        if (r != OK) {
                SLABFREE(staged);
                pb_free(pb);
                return r;
        }

        pb_unreferenced(region, ph, 0);
        pb_link(ph, pb, ph->offset, region);
        USE(ph,
                ph->memtype = &mem_type_anon;
#if SANITYCHECKS
                ph->written = staged->written;
#endif
        );
        SLABFREE(staged);

        return MAP_PF_PUBLISHED;

release:
        free_mem(new_page_cl, 1);
        return r;
}
