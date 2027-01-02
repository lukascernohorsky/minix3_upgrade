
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
#include <stdlib.h>
#include <string.h>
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
#include "memtype.h"
#include "regionavl.h"
#include "checked_range.h"
#if defined(__x86_64__) && defined(__LP64__)
#include "pt64_vm_boot_image.h"
#endif

static struct vir_region *map_copy_region(struct vmproc *vmp, struct
	vir_region *vr);

void map_region_init(void)
{
}

/* Census includes the ordinary process table and, natively, valid retired
 * exec images. The separate unpublished exec staging record is not an
 * admitted or retired mapped-file owner. Never dispatch kernel work here. */
size_t vm_metadata_image_count(void)
{
#if defined(__x86_64__) && defined(__LP64__)
    return VMP_NR + NR_PROCS;
#else
    return VMP_NR;
#endif
}

const struct vmproc *vm_metadata_image_at(size_t index)
{
    if (index<VMP_NR)
        return (vmproc[index].vm_flags&VMF_INUSE) ? &vmproc[index] : NULL;
#if defined(__x86_64__) && defined(__LP64__)
    return pt_native_retired_metadata_at(index-VMP_NR);
#else
    return NULL;
#endif
}

static void map_printregion(struct vir_region *vr)
{
	unsigned int i;
	struct phys_region *ph;
	printf("map_printmap: map_name: %s\n", vr->def_memtype->name);
	printf("\t%lx (len 0x%lx, %lukB), %p, %s\n",
		vr->vaddr, vr->length, vr->length/1024,
		vr->def_memtype->name,
		(vr->flags & VR_WRITABLE) ? "writable" : "readonly");
	printf("\t\tphysblocks:\n");
	for(i = 0; i < vr->length/VM_PAGE_SIZE; i++) {
		if(!(ph=vr->physblocks[i])) continue;
		printf("\t\t@ %lx (refs %u): phys 0x%lx, %s\n",
			(vr->vaddr + ph->offset),
			ph->ph->refcount, ph->ph->phys,
		pt_writable(vr->parent, vr->vaddr + ph->offset) ? "W" : "R");
		
	}
}

struct phys_region *physblock_get(struct vir_region *region, vir_bytes offset)
{
	int i;
	struct phys_region *foundregion;
	assert(!(offset % VM_PAGE_SIZE));
	assert( /* offset >= 0 && */ offset < region->length);
	i = offset/VM_PAGE_SIZE;
	if((foundregion =  region->physblocks[i]))
		assert(foundregion->offset == offset);
	return foundregion;
}

void physblock_set(struct vir_region *region, vir_bytes offset,
	struct phys_region *newphysr)
{
	int i;
	struct vmproc *proc;
	assert(!(offset % VM_PAGE_SIZE));
	assert( /* offset >= 0 && */ offset < region->length);
	i = offset/VM_PAGE_SIZE;
	proc = region->parent;
	assert(proc);
	if(newphysr) {
		assert(!region->physblocks[i]);
		assert(newphysr->offset == offset);
		proc->vm_total += VM_PAGE_SIZE;
		if (proc->vm_total > proc->vm_total_max)
			proc->vm_total_max = proc->vm_total;
	} else {
		assert(region->physblocks[i]);
		proc->vm_total -= VM_PAGE_SIZE;
	}
	region->physblocks[i] = newphysr;
}

/*===========================================================================*
 *				map_printmap				     *
 *===========================================================================*/
void map_printmap(struct vmproc *vmp)
{
	struct vir_region *vr;
	region_iter iter;

	printf("memory regions in process %d:\n", vmp->vm_endpoint);

	region_start_iter_least(&vmp->vm_regions_avl, &iter);
	while((vr = region_get_iter(&iter))) {
		map_printregion(vr);
		region_incr_iter(&iter);
	}
}

static struct vir_region *getnextvr(struct vir_region *vr)
{
	struct vir_region *nextvr;
	region_iter v_iter;
	SLABSANE(vr);
	region_start_iter(&vr->parent->vm_regions_avl, &v_iter, vr->vaddr, AVL_EQUAL);
	assert(region_get_iter(&v_iter));
	assert(region_get_iter(&v_iter) == vr);
	region_incr_iter(&v_iter);
	nextvr = region_get_iter(&v_iter);
	if(!nextvr) return NULL;
	SLABSANE(nextvr);
	assert(vr->parent == nextvr->parent);
	assert(vr->vaddr < nextvr->vaddr);
	assert(vr->vaddr + vr->length <= nextvr->vaddr);
	return nextvr;
}

static int pr_writable(struct vir_region *vr, struct phys_region *pr)
{
	assert(pr->memtype->writable);
	return ((vr->flags & VR_WRITABLE) && pr->memtype->writable(pr));
}

#if SANITYCHECKS

/*===========================================================================*
 *				map_sanitycheck_pt			     *
 *===========================================================================*/
static int map_sanitycheck_pt(struct vmproc *vmp,
	struct vir_region *vr, struct phys_region *pr)
{
	struct phys_block *pb = pr->ph;
	int rw;
	int r;

	if(pr_writable(vr, pr))
		rw = PTF_WRITE;
	else
		rw = PTF_READ;

	r = pt_writemap(vmp, &vmp->vm_pt, vr->vaddr + pr->offset,
	  pb->phys, VM_PAGE_SIZE, PTF_PRESENT | PTF_USER | rw, WMF_VERIFY);

	if(r != OK) {
		printf("proc %d phys_region 0x%lx sanity check failed\n",
			vmp->vm_endpoint, pr->offset);
		map_printregion(vr);
	}

	return r;
}

/*===========================================================================*
 *				map_sanitycheck			     *
 *===========================================================================*/
void map_sanitycheck(const char *file, int line)
{
/* Metadata passes count both active and retired images. The iterator
 * traverses a shallow copy of the AVL root, so no retired tree is changed. */
#define ALLREGIONS(retired, regioncode, physcode) \
    for (size_t scan=0; scan<((retired) ? vm_metadata_image_count() : VMP_NR); ++scan) { \
        const struct vmproc *image=vm_metadata_image_at(scan); \
        vir_bytes voffset; \
        region_iter v_iter; \
        struct vir_region *vr; \
        if (!image) continue; \
        region_avl entries=image->vm_regions_avl; \
        region_start_iter_least(&entries, &v_iter); \
        while ((vr=region_get_iter(&v_iter))) { \
            struct phys_region *pr; \
            regioncode; \
            for (voffset=0; voffset<vr->length; voffset+=VM_PAGE_SIZE) { \
                if (!(pr=physblock_get(vr,voffset))) continue; \
                physcode; \
            } \
            region_incr_iter(&v_iter); \
        } \
    }

#define MYSLABSANE(s) MYASSERT(slabsane_f(__FILE__, __LINE__, s, sizeof(*(s))))
	/* Basic pointers check. */
	ALLREGIONS(1,MYSLABSANE(vr),MYSLABSANE(pr); MYSLABSANE(pr->ph);MYSLABSANE(pr->parent));
	ALLREGIONS(1,if (scan>=VMP_NR) MYASSERT(vr->parent==image);,MYASSERT(pr->parent == vr););

	/* Do counting for consistency check. */
	ALLREGIONS(1,;,USE(pr->ph, pr->ph->seencount = 0;););
	ALLREGIONS(1,;,MYASSERT(pr->offset == voffset););
	ALLREGIONS(1,;,USE(pr->ph, pr->ph->seencount++;);
		if(pr->ph->seencount == 1) {
			if(pr->memtype->ev_sanitycheck)
				pr->memtype->ev_sanitycheck(pr, file, line);
		}
	);

	/* Do consistency check. */
	ALLREGIONS(1,{ struct vir_region *nextvr = getnextvr(vr);
		if(nextvr) {
			MYASSERT(vr->vaddr < nextvr->vaddr);
			MYASSERT(vr->vaddr + vr->length <= nextvr->vaddr);
		}
		}
		MYASSERT(!(vr->vaddr % VM_PAGE_SIZE));,	
        /* seencount contains only actual regions, not cache ownership.
         * Do not change it during the per-mapping verification pass. */
		if(!pb_mapping_refs_match(pr->ph, pr->ph->seencount)) {
			/* Printing a retired map can itself ask about live PTEs. */
			if (scan<VMP_NR) map_printmap(&vmproc[scan]);
			printf("ph in vr %p: 0x%lx  refcount %u "
				"but mapping count %u\n",
				vr, pr->offset,
				pr->ph->refcount, pr->ph->seencount);
		}
		{
			u32_t n_others = 0;
			struct phys_region *others;
			if(pr->ph->refcount > 0) {
				MYASSERT(pr->ph->firstregion);
				if(pr->ph->refcount == 1) {
					MYASSERT(pr->ph->firstregion == pr);
				}
			} else {
				MYASSERT(!pr->ph->firstregion);
			}
			for(others = pr->ph->firstregion; others;
				others = others->next_ph_list) {
				MYSLABSANE(others);
				MYASSERT(others->ph == pr->ph);
				n_others++;
			}
			MYASSERT(pb_mapping_refs_match(pr->ph, n_others));
		}
		MYASSERT(pb_mapping_refs_match(pr->ph, pr->ph->seencount));
		MYASSERT(!(pr->offset % VM_PAGE_SIZE)););
	/* Only active images are eligible for the existing live PTE check. */
	ALLREGIONS(0,,MYASSERT(map_sanitycheck_pt(&vmproc[scan], vr, pr) == OK));
#undef ALLREGIONS
}

#endif

/*=========================================================================*
 *				map_ph_writept				*
 *=========================================================================*/
int map_ph_writept(struct vmproc *vmp, struct vir_region *vr,
	struct phys_region *pr)
{
	int flags = PTF_PRESENT | PTF_USER;
	struct phys_block *pb = pr->ph;

	assert(vr);
	assert(pr);
	assert(pb);

	assert(!(vr->vaddr % VM_PAGE_SIZE));
	assert(!(pr->offset % VM_PAGE_SIZE));
	assert(pb->refcount > 0);

	if(pr_writable(vr, pr))
		flags |= PTF_WRITE;
	else
		flags |= PTF_READ;


	if(vr->def_memtype->pt_flags)
		flags |= vr->def_memtype->pt_flags(vr);

	if(pt_writemap(vmp, &vmp->vm_pt, vr->vaddr + pr->offset,
			pb->phys, VM_PAGE_SIZE, flags,
#if SANITYCHECKS
	  	!pr->written ? 0 :
#endif
	  	WMF_OVERWRITE) != OK) {
	    printf("VM: map_writept: pt_writemap failed\n");
	    return ENOMEM;
	}

#if SANITYCHECKS
	USE(pr, pr->written = 1;);
#endif

	return OK;
}

#define SLOT_FAIL ((vir_bytes) -1)

/*===========================================================================*
 *				region_find_slot_range			     *
 *===========================================================================*/
static vir_bytes region_find_slot_range(struct vmproc *vmp,
		vir_bytes minv, vir_bytes maxv, vir_bytes length)
{
	struct vir_region *lastregion;
	vir_bytes startv = 0;
	int foundflag = 0;
	region_iter iter;

	SANITYCHECK(SCL_FUNCTIONS);

	/* Avoid wrapping the exclusive end or an impossible fixed request. */
	if (!length || length % VM_PAGE_SIZE || minv % VM_PAGE_SIZE)
		return SLOT_FAIL;
	if (maxv == 0) {
		if (length > (vir_bytes)-1 - minv)
			return SLOT_FAIL;
		maxv = minv + length;
	}
	if (minv >= maxv || length > maxv - minv)
		return SLOT_FAIL;

#define FREEVRANGE_TRY(rangestart, rangeend) {		\
	vir_bytes frstart = (rangestart), frend = (rangeend);	\
	frstart = MAX(frstart, minv);				\
	frend   = MIN(frend, maxv);				\
	if(frend > frstart && (frend - frstart) >= length) {	\
		startv = frend-length;				\
		foundflag = 1;					\
	} }

#define FREEVRANGE(start, end) { \
	vir_bytes gapstart = (start), gapend = (end); \
	assert(!foundflag); \
	if (gapend > gapstart && gapend - gapstart >= 2 * VM_PAGE_SIZE) { \
		FREEVRANGE_TRY(gapstart + VM_PAGE_SIZE, gapend - VM_PAGE_SIZE); \
	} \
	if(!foundflag) { \
		FREEVRANGE_TRY(gapstart, gapend); \
	} \
}


	/* find region after maxv. */
	region_start_iter(&vmp->vm_regions_avl, &iter, maxv, AVL_GREATER_EQUAL);
	lastregion = region_get_iter(&iter);

	if(!lastregion) {
		/* This is the free virtual address space after the last region. */
		region_start_iter(&vmp->vm_regions_avl, &iter, maxv, AVL_LESS);
		lastregion = region_get_iter(&iter);
		FREEVRANGE(lastregion ?
			lastregion->vaddr+lastregion->length : 0, VM_DATATOP);
	}

	if(!foundflag) {
		struct vir_region *vr;
		while((vr = region_get_iter(&iter)) && !foundflag) {
			struct vir_region *nextvr;
			region_decr_iter(&iter);
			nextvr = region_get_iter(&iter);
			FREEVRANGE(nextvr ? nextvr->vaddr+nextvr->length : 0,
			  vr->vaddr);
		}
	}

	if(!foundflag) {
		return SLOT_FAIL;
	}

	/* However we got it, startv must be in the requested range. */
	assert(startv >= minv);
	assert(startv < maxv);
	assert(startv + length <= maxv);

	/* remember this position as a hint for next time. */
	vmp->vm_region_top = startv + length;

	return startv;
}

/*===========================================================================*
 *				region_find_slot			     *
 *===========================================================================*/
static vir_bytes region_find_slot(struct vmproc *vmp,
		vir_bytes minv, vir_bytes maxv, vir_bytes length)
{
	vir_bytes v, hint = vmp->vm_region_top;

	/* use the top of the last inserted region as a minv hint if
	 * possible. remember that a zero maxv is a special case.
	 */

	if(maxv && hint < maxv && hint >= minv) {
		v = region_find_slot_range(vmp, minv, hint, length);

		if(v != SLOT_FAIL)
			return v;
	}

	return region_find_slot_range(vmp, minv, maxv, length);
}

static unsigned int phys_slot(vir_bytes len)
{
	assert(!(len % VM_PAGE_SIZE));
	return len / VM_PAGE_SIZE;
}

/* Region IDs are observed by shared aliases and asynchronous file I/O.
 * Do not allow a recycled ID to identify a different mapping. Zero is
 * reserved for absence; exhaustion is a normal allocation failure. */
static u32_t region_next_id(u32_t *last)
{
	if (*last == UINT32_MAX) return 0;
	return ++*last;
}

static struct vir_region *region_new(struct vmproc *vmp, vir_bytes startv, vir_bytes length,
	int flags, mem_type_t *memtype)
{
	struct vir_region *newregion;
	struct phys_region **newphysregions;
	static u32_t last_id;
	int slots = phys_slot(length);
	u32_t id = region_next_id(&last_id);

	if (!id) return NULL;
	if(!(SLABALLOC(newregion))) {
		printf("vm: region_new: could not allocate\n");
		return NULL;
	}

	/* Fill in node details. */
USE(newregion,
	memset(newregion, 0, sizeof(*newregion));
	newregion->vaddr = startv;
	newregion->length = length;
	newregion->flags = flags;
	newregion->def_memtype = memtype;
	newregion->remaps = 0;
	newregion->id = id;
	newregion->lower = newregion->higher = NULL;
	newregion->parent = vmp;);

	if(!(newphysregions = calloc(slots, sizeof(struct phys_region *)))) {
		printf("VM: region_new: allocating phys blocks failed\n");
		SLABFREE(newregion);
		return NULL;
	}

	USE(newregion, newregion->physblocks = newphysregions;);

	return newregion;
}

/*===========================================================================*
 *				map_page_region				     *
 *===========================================================================*/
#if defined(__x86_64__) && defined(__LP64__)
/* The original boot payload frames already belong to the initial root.
 * These records describe them, rather than allocate or free them. Until
 * dynamic-root ownership is implemented, a pinned region cannot be COW
 * copied or faulted in through the common anonymous-memory path. */
static int boot_pinned_unref(struct phys_region *pr)
{
    assert(pr->ph->refcount==0);
    return OK;
}

static int boot_pinned_copy(struct vir_region *old, struct vir_region *new)
{
    (void)old; (void)new;
    return ENOTSUP;
}

static int boot_pinned_writable(struct phys_region *pr)
{
    return pr->ph->refcount==1;
}

static int boot_pinned_flags(struct vir_region *vr)
{
    return (vr->flags&VR_BOOT_EXEC) ? PTF_EXEC : 0;
}

static int boot_pinned_fault(struct vmproc *vmp, struct vir_region *vr,
    struct phys_region *pr, int write, vfs_callback_t cb, void *state,
    int len, int *io)
{
    (void)vmp; (void)vr; (void)pr; (void)write; (void)cb;
    (void)state; (void)len; (void)io;
    return EFAULT;
}

static mem_type_t boot_pinned_type = {
    .name="native pinned boot image",
    .ev_unreference=boot_pinned_unref,
    .ev_copy=boot_pinned_copy,
    .ev_pagefault=boot_pinned_fault,
    .writable=boot_pinned_writable,
    .pt_flags=boot_pinned_flags,
};

static unsigned boot_region_flags(unsigned prot)
{
    return VR_BOOT_PINNED | ((prot&VM_PT64_WRITE) ? VR_WRITABLE : 0) |
        ((prot&VM_PT64_EXEC) ? VR_BOOT_EXEC : 0);
}

/* A cloned anonymous region remains physically owned by the detached
 * construction tree, just like every other fork leaf. Retain its origin
 * explicitly rather than confusing it with ELF/stack/heap metadata.
 * This marker neither admits ordinary mutable mappings nor transfers
 * physical ownership; map_fork_regions_transfer performs that transaction
 * before an ordinary child is admitted. */
static int boot_pinned_region_flags_match(const struct vmproc *vmp,
    const struct vir_region *vr, unsigned prot)
{
    unsigned expected=boot_region_flags(prot);
    if (vr->flags==expected) return 1;
    return vmp->vm_slot>=NR_BOOT_MODULES && !vmp->vm_boot &&
        vr->flags==(expected|VR_BOOT_FORK_ANON) &&
        prot==(VM_PT64_USER|VM_PT64_WRITE) &&
        vr->vaddr>=MINIX_AMD64_USER_ANON_BASE &&
        vr->vaddr<MINIX_AMD64_USER_ANON_END && vr->length &&
        vr->length<=MINIX_AMD64_USER_ANON_END-vr->vaddr;
}

static int native_region_pages_valid(const struct vm_pt64_user_page *pages,
    size_t count)
{
    if (!pages || !count || count>PT64_BOOT_BIND_PAGES) return 0;
    for (size_t i=0;i<count;++i) {
        const struct vm_pt64_user_page *page=&pages[i];
        if (!page->va || !page->phys || ((page->va|page->phys)&(VM_PAGE_SIZE-1)) ||
            page->va>=kernel_boot_info.user_end ||
            VM_PAGE_SIZE>kernel_boot_info.user_end-page->va ||
            page->phys>=MINIX_AMD64_BOOT_ALLOC_LIMIT ||
            !(page->prot&VM_PT64_USER) ||
            (page->prot&~(VM_PT64_USER|VM_PT64_EXEC|VM_PT64_WRITE)) ||
            (page->prot&(VM_PT64_EXEC|VM_PT64_WRITE))==(VM_PT64_EXEC|VM_PT64_WRITE) ||
            (i && page->va<=pages[i-1].va)) return 0;
        for (size_t j=0;j<i;++j)
            if (page->phys==pages[j].phys) return 0;
    }
    return 1;
}

/* Roll back metadata only while the original construction root is
 * inactive. The payload allocator remains its sole physical owner. */
void map_boot_regions_clear(struct vmproc *vmp)
{
    assert(vmp && vmp->vm_pt.state==PT64_VM_INACTIVE);
    struct vir_region *vr;
    while ((vr=region_search_root(&vmp->vm_regions_avl))) {
        assert(vr->def_memtype==&boot_pinned_type);
        region_remove(&vmp->vm_regions_avl,vr->vaddr);
        if (map_free(vr)!=OK) panic("VM: native boot metadata rollback");
    }
    assert(!vmp->vm_total);
}

static int map_native_regions_add(struct vmproc *vmp,
    const struct vm_pt64_user_page *pages, size_t count, int staged)
{
    if (!vmp || vmp->vm_slot<0 || vmp->vm_slot>=NR_PROCS ||
        (staged ? (vmp==&vmproc[vmp->vm_slot] || vmp->vm_slot<NR_BOOT_MODULES) :
            vmp!=&vmproc[vmp->vm_slot]) ||
        !((vmp->vm_slot==INIT_PROC_NR && vmp->vm_endpoint==INIT_PROC_NR) ||
          vm_native_rs_image(vmp) ||
          (vmp->vm_slot>=NR_BOOT_MODULES && vmp->vm_endpoint==NONE &&
           !vmp->vm_boot && (vmp->vm_flags&VMF_INUSE))) ||
        vmp->vm_pt.state!=PT64_VM_INACTIVE ||
        region_search_root(&vmp->vm_regions_avl) || vmp->vm_total ||
        !native_region_pages_valid(pages,count)) return EINVAL;
    vir_bytes previous_max=vmp->vm_total_max;
    for (size_t first=0;first<count;) {
        size_t end=first+1;
        while (end<count && pages[end].va==pages[end-1].va+VM_PAGE_SIZE &&
            pages[end].prot==pages[first].prot) ++end;
        struct vir_region *vr=region_new(vmp,pages[first].va,
            (end-first)*VM_PAGE_SIZE,boot_region_flags(pages[first].prot),
            &boot_pinned_type);
        if (!vr) goto nomem;
        region_insert(&vmp->vm_regions_avl,vr);
        for (size_t i=first;i<end;++i) {
            /* On failed metadata allocation, pb_free(MAP_NONE) cannot
             * release the already-owned payload frame. Publish its real
             * physical identity only after linking the reference. */
            struct phys_block *pb=pb_new(MAP_NONE);
            if (!pb) goto nomem;
            if (!pb_reference(pb,(i-first)*VM_PAGE_SIZE,vr,&boot_pinned_type)) {
                pb_free(pb);
                goto nomem;
            }
            USE(pb,pb->phys=pages[i].phys;);
        }
        first=end;
    }
    return OK;
nomem:
    map_boot_regions_clear(vmp);
    vmp->vm_total_max=previous_max;
    return ENOMEM;
}

int map_boot_regions_add(struct vmproc *vmp,
    const struct vm_pt64_user_page *pages,size_t count)
{
    return map_native_regions_add(vmp,pages,count,0);
}

int map_exec_regions_add(struct vmproc *vmp,
    const struct vm_pt64_user_page *pages,size_t count)
{
    return map_native_regions_add(vmp,pages,count,1);
}

/* Only a normal dynamic anonymous image can retain empty region slots.
 * INIT and boot services still use fully resident eager anonymous pages.
 * A NULL phys_region has no payload owner; an allocated MAP_NONE record
 * or an incomplete publication is not a stable hole. */
static int native_anon_holes_allowed(const struct vmproc *vmp)
{
    return vmp->vm_slot>=NR_BOOT_MODULES && vmp->vm_slot<NR_PROCS &&
        !vmp->vm_boot;
}

static int native_borrowed_file_slot(struct vir_region *,vir_bytes,
    struct vm_native_borrowed_file_ref *);

/* Preserve the parent's exact virtual region topology across detached fork
 * preparation. The existing clone transaction copied only resident leaves;
 * it must not merge adjacent independently allocated regions merely because
 * their protections match. Empty anonymous slots consume no copied leaf.
 * All copied payload frames still belong to the detached tree. File
 * backing is inherited as a reference; clean borrowed pages become lazy
 * child slots and only private COW payloads have to be copied. */
int map_fork_regions_add(struct vmproc *parent, struct vmproc *child,
    const struct vm_pt64_user_page *pages,size_t count)
{
    if (!parent || !child || parent==child || parent->vm_slot<0 ||
        parent->vm_slot>=NR_PROCS || parent!=&vmproc[parent->vm_slot] ||
        (parent->vm_slot==INIT_PROC_NR ? parent->vm_endpoint!=INIT_PROC_NR :
            (parent->vm_slot<NR_BOOT_MODULES || parent->vm_boot)) ||
        parent->vm_pt.state!=PT64_VM_SEALED ||
        !(parent->vm_flags&VMF_INUSE) || (parent->vm_flags&VMF_EXITING) ||
        child->vm_slot<NR_BOOT_MODULES || child->vm_slot>=NR_PROCS ||
        child!=&vmproc[child->vm_slot] || child->vm_endpoint!=NONE ||
        child->vm_boot || !(child->vm_flags&VMF_INUSE) ||
        (child->vm_flags&VMF_EXITING) ||
        child->vm_pt.state!=PT64_VM_INACTIVE ||
        region_search_root(&child->vm_regions_avl) || child->vm_total ||
        !native_region_pages_valid(pages,count)) return EINVAL;

    /* Validate the complete source topology before allocating child
     * metadata. The parent inventory and detached leaf array are sorted
     * independently; require exactly one copied leaf per resident slot. */
    size_t i=0,borrowed=0;
    region_iter it;
    struct vir_region *vr;
    region_start_iter_least(&parent->vm_regions_avl,&it);
    while ((vr=region_get_iter(&it))) {
        if (vr->parent!=parent || !vr->length || (vr->length%VM_PAGE_SIZE) ||
            !vr->vaddr || vr->vaddr%VM_PAGE_SIZE ||
            vr->vaddr>=kernel_boot_info.user_end ||
            vr->length>kernel_boot_info.user_end-vr->vaddr) return EFAULT;
        int anon=vr->def_memtype==&mem_type_anon;
        int file=vr->def_memtype==&mem_type_mappedfile;
        unsigned prot=VM_PT64_USER|VM_PT64_WRITE;
        if (file) {
            const struct fdref *fd=vr->param.file.fdref;
            if (!native_anon_holes_allowed(parent) || !vr->param.file.inited ||
                !fd || fd->fd<0 || fd->refcount<=0 || !fd->close_request ||
                fd->dev==NO_DEV || fd->ino==VMC_NO_INODE || vr->param.file.clearend ||
                (vr->flags!=0 && vr->flags!=VR_WRITABLE) ||
                (vr->param.file.shared && (vr->flags&VR_WRITABLE)) ||
                vr->vaddr<MINIX_AMD64_USER_ANON_BASE ||
                vr->vaddr>=MINIX_AMD64_USER_ANON_END ||
                vr->length>MINIX_AMD64_USER_ANON_END-vr->vaddr ||
                vr->param.file.offset%VM_PAGE_SIZE || vr->param.file.offset>INT64_MAX ||
                vr->length>(u64_t)INT64_MAX-vr->param.file.offset)
                return EFAULT;
        } else if (anon) {
            if (vr->flags!=(VR_ANON|VR_WRITABLE) ||
                vr->vaddr<MINIX_AMD64_USER_ANON_BASE ||
                vr->vaddr>=MINIX_AMD64_USER_ANON_END ||
                vr->length>MINIX_AMD64_USER_ANON_END-vr->vaddr)
                return EFAULT;
        } else {
            if (vr->def_memtype!=&boot_pinned_type || i>=count ||
                vr->vaddr!=pages[i].va || vr->length/VM_PAGE_SIZE>count-i ||
                !boot_pinned_region_flags_match(parent,vr,pages[i].prot))
                return EFAULT;
            prot=pages[i].prot;
        }
        for (vir_bytes off=0;off<vr->length;off+=VM_PAGE_SIZE) {
            struct phys_region *pr=physblock_get(vr,off);
            if (!pr && anon && native_anon_holes_allowed(parent)) {
                /* The live parent inventory already checked that this
                 * slot does not describe a resident kernel leaf. */
                continue;
            }
            if (file && (!pr || pr->memtype==&mem_type_mappedfile)) {
                struct vm_native_borrowed_file_ref ref;
                if (native_borrowed_file_slot(vr,off,&ref)!=OK) return EFAULT;
                if (ref.kind==VM_NATIVE_BORROWED_RESIDENT &&
                    ++borrowed>PT64_BOOT_BIND_PAGES-count) return E2BIG;
                continue;
            }
            if (file && (vr->param.file.shared || !(vr->flags&VR_WRITABLE) ||
                !pr || !pr->ph || pr->ph->flags)) return EFAULT;
            if (i>=count || !pb_exclusive_mapping(pr) || pr->parent!=vr ||
                pr->offset!=off || pr->memtype!=(file ? &mem_type_anon : vr->def_memtype) ||
                !pr->ph->phys || pr->ph->phys==MAP_NONE ||
                pr->ph->phys>=MINIX_AMD64_BOOT_ALLOC_LIMIT ||
                pr->ph->phys%VM_PAGE_SIZE ||
                pages[i].va!=vr->vaddr+off || pages[i].prot!=prot ||
                pages[i].phys==pr->ph->phys) return EFAULT;
            ++i;
        }
        region_incr_iter(&it);
    }
    if (i!=count || parent->vm_total!=(count+borrowed)*VM_PAGE_SIZE) return EFAULT;

    /* The original payload owner is the construction tree. Stage only
     * metadata references; on any allocation failure clear these without
     * freeing a payload frame. The caller discards the detached tree. */
    vir_bytes previous_max=child->vm_total_max;
    i=0;
    region_start_iter_least(&parent->vm_regions_avl,&it);
    while ((vr=region_get_iter(&it))) {
        int anon=vr->def_memtype==&mem_type_anon;
        int file=vr->def_memtype==&mem_type_mappedfile;
        unsigned flags=file ? vr->flags :
            boot_region_flags(anon ? VM_PT64_USER|VM_PT64_WRITE : pages[i].prot);
        if (anon || (vr->flags&VR_BOOT_FORK_ANON))
            flags|=VR_BOOT_FORK_ANON;
        struct vir_region *copy=region_new(child,vr->vaddr,vr->length,
            flags,file ? &mem_type_mappedfile : &boot_pinned_type);
        if (!copy) goto nomem;
        if (file && (!vr->def_memtype->ev_copy || vr->def_memtype->ev_copy(vr,copy)!=OK))
            panic("VM: validated file reference copy invariant");
        region_insert(&child->vm_regions_avl,copy);
        for (vir_bytes off=0;off<copy->length;off+=VM_PAGE_SIZE) {
            struct phys_region *source=physblock_get(vr,off);
            if ((anon && !source) || (file &&
                (!source || source->memtype==&mem_type_mappedfile))) continue;
            struct phys_block *pb=pb_new(MAP_NONE);
            if (!pb) goto nomem;
            if (!pb_reference(pb,off,copy,&boot_pinned_type)) {
                pb_free(pb);
                goto nomem;
            }
            USE(pb,pb->phys=pages[i].phys;);
            ++i;
        }
        region_incr_iter(&it);
    }
    assert(i==count);
    return OK;
nomem:
    map_fork_regions_discard(child);
    child->vm_total_max=previous_max;
    return ENOMEM;
}

/* A fork allocation remains unpublished until the kernel accepts the
 * complete copied-page manifest. Retire only the anonymous leaf in the
 * VM-private construction tree (not the future live kernel tree), then
 * transfer its payload ownership to that exact region reference. The
 * retained array is always the complete inventory of frames that still
 * belong to the construction tree, including on partial failure. */
int map_fork_regions_transfer(struct vmproc *child,
    const struct pt64_vm_boot_page *pages,size_t count,
    struct pt64_vm_boot_page *retained,size_t *retained_count)
{
    if (!child || !pages || !retained || !retained_count || pages==retained ||
        !count || count>PT64_BOOT_BIND_PAGES ||
        child->vm_pt.state!=PT64_VM_INACTIVE) return EINVAL;
    memcpy(retained,pages,count*sizeof(*pages));
    *retained_count=count;
    /* Preflight every detached leaf and its sole metadata reference
     * before changing the first owner. The kernel still receives pages. */
    for (size_t i=0;i<count;++i) {
        struct phys_region *pr=NULL;
        struct vir_region *vr=map_lookup(child,pages[i].va,&pr);
        struct vm_pt64_mapping leaf;
        if (!vr || vr->parent!=child) return EFAULT;
        int file=vr->def_memtype==&mem_type_mappedfile;
        if ((!file && (vr->def_memtype!=&boot_pinned_type ||
                !boot_pinned_region_flags_match(child,vr,pages[i].prot))) ||
            (file && (!vr->param.file.inited || !vr->param.file.fdref ||
                vr->param.file.shared || vr->flags!=VR_WRITABLE ||
                pages[i].prot!=(VM_PT64_USER|VM_PT64_WRITE))) ||
            !pb_exclusive_mapping(pr) || pr->parent!=vr ||
            pr->memtype!=&boot_pinned_type || pr->ph->phys!=pages[i].phys ||
            vm_pt64_lookup(&child->vm_pt.pt_tree,pages[i].va,&leaf)!=VM_PT64_OK ||
            leaf.phys!=pages[i].phys || leaf.prot!=pages[i].prot)
            return EFAULT;
    }
    size_t keep=0;
    for (size_t i=0;i<count;++i) {
        struct phys_region *pr=NULL;
        struct vir_region *vr=map_lookup(child,pages[i].va,&pr);
        assert(vr && pr);
        if (!(vr->flags&VR_BOOT_FORK_ANON) && vr->def_memtype!=&mem_type_mappedfile) {
            retained[keep++]=pages[i];
            continue;
        }
        int r=pt_writemap(NULL,&child->vm_pt,pages[i].va,MAP_NONE,
            VM_PAGE_SIZE,0,WMF_OVERWRITE);
        struct vm_pt64_mapping observed;
        int status=vm_pt64_lookup(&child->vm_pt.pt_tree,pages[i].va,&observed);
        if (r!=OK) {
            /* The ordinary page-table transaction leaves the original
             * leaf on failure; never let both owners release its frame. */
            if (status!=VM_PT64_OK || observed.phys!=pages[i].phys ||
                observed.prot!=pages[i].prot)
                panic("VM: detached fork owner transfer rollback");
            for (;i<count;++i) retained[keep++]=pages[i];
            *retained_count=keep;
            return r;
        }
        if (status!=VM_PT64_MISSING)
            panic("VM: detached fork owner transfer did not remove leaf");
        /* No fallible operation between removing the leaf and installing
         * its one new payload owner. The independent physical allocator
         * still records the frame as allocated throughout. */
        pr->memtype=&mem_type_anon;
    }
    *retained_count=keep;
    region_iter it;
    struct vir_region *vr;
    region_start_iter_least(&child->vm_regions_avl,&it);
    while ((vr=region_get_iter(&it))) {
        if (vr->flags&VR_BOOT_FORK_ANON) {
            for (vir_bytes off=0;off<vr->length;off+=VM_PAGE_SIZE) {
                struct phys_region *pr=physblock_get(vr,off);
                assert(!pr || pr->memtype==&mem_type_anon);
            }
            vr->def_memtype=&mem_type_anon;
            vr->flags=VR_ANON|VR_WRITABLE;
        }
        region_incr_iter(&it);
    }
    return OK;
}

/* Rollback before kernel admission. Pinned references release metadata
 * only; the already transferred anonymous references release their
 * exact frames. The caller separately discards the retained tree. */
void map_fork_regions_discard(struct vmproc *child)
{
    assert(child && child->vm_pt.state==PT64_VM_INACTIVE);
    struct vir_region *vr;
    while ((vr=region_search_root(&child->vm_regions_avl))) {
        region_remove(&child->vm_regions_avl,vr->vaddr);
        if (map_free(vr)!=OK) panic("VM: native fork region rollback");
    }
    assert(!child->vm_total);
}

/* Both the old retired record and the new live record retain valid
 * region ownership after their serialized vmproc move. */
void map_exec_regions_reparent(struct vmproc *vmp)
{
    region_iter it;
    struct vir_region *vr;
    region_start_iter_least(&vmp->vm_regions_avl,&it);
    while ((vr=region_get_iter(&it))) {
        /* Preflight has captured the typed inventory of the image.
         * The move changes only the region's address-space owner. File
         * references and per-page owners remain attached to the region,
         * including clean borrowed pages, private COW and lazy holes. */
        assert(vr->def_memtype==&boot_pinned_type ||
            vr->def_memtype==&mem_type_anon ||
            vr->def_memtype==&mem_type_mappedfile);
        if (vr->def_memtype==&mem_type_mappedfile) {
            assert(vr->param.file.inited && vr->param.file.fdref &&
                vr->param.file.fdref->refcount>0);
        }
        vr->parent=vmp;
        region_incr_iter(&it);
    }
}

/* Inventory of borrowed file metadata, deliberately separate from the
 * exclusive construction/anonymous frame inventory. This is observation
 * only: it neither verifies kernel leaves nor permits their publication. */
static int native_borrowed_file_slot(struct vir_region *vr,
    vir_bytes off, struct vm_native_borrowed_file_ref *ref)
{
    struct phys_region *pr=physblock_get(vr,off);
    *ref=(struct vm_native_borrowed_file_ref){
        vr->vaddr+off,vr->param.file.offset+off,vr->param.file.fdref,NULL,
        VM_NATIVE_BORROWED_HOLE
    };
    if (!pr) return OK;
    if (!pr->ph || pr->parent!=vr || pr->offset!=off ||
        pr->memtype!=&mem_type_mappedfile || pr->ph->phys==MAP_NONE ||
        !pr->ph->phys || pr->ph->phys>=MINIX_AMD64_BOOT_ALLOC_LIMIT ||
        pr->ph->phys%VM_PAGE_SIZE) return EFAULT;
    const struct phys_block *pb=pr->ph;
    u32_t mappings=0;
    int found=0;
    for (const struct phys_region *p=pb->firstregion;p;p=p->next_ph_list) {
        if (mappings>=pb->refcount || p->ph!=pb) return EFAULT;
        ++mappings;
        if (p==pr) found=1;
        /* Different retained descriptors may name the same file.
         * Compare object identity and file offset, not descriptor number
         * or pointer identity. The independent filesystem/cache owner
         * is checked by its own publication path. */
        if (p->memtype==&mem_type_mappedfile) {
            const struct vir_region *alias=p->parent;
            const struct fdref *file=ref->file;
            if (!alias || alias->def_memtype!=&mem_type_mappedfile ||
                !alias->param.file.inited || !alias->param.file.fdref ||
                alias->param.file.fdref->dev!=file->dev ||
                alias->param.file.fdref->ino!=file->ino ||
                p->offset>=alias->length ||
                p->offset%VM_PAGE_SIZE ||
                alias->param.file.offset>INT64_MAX ||
                p->offset>(u64_t)INT64_MAX-alias->param.file.offset ||
                alias->param.file.offset+p->offset!=ref->file_offset)
                return EFAULT;
        }
    }
    if (!found || !pb_mapping_refs_match(pb,mappings)) return EFAULT;
    /* Cache membership and its independent native pin may have ended;
     * an existing mapping still owns its reference to the same block. */
    ref->block=pb;
    ref->kind=VM_NATIVE_BORROWED_RESIDENT;
    return OK;
}

int map_native_borrowed_file_inventory(const struct vmproc *vmp,
    struct vm_native_borrowed_file_ref *refs,size_t *count,size_t capacity)
{
    if (!vmp || !count || capacity>PT64_BOOT_BIND_PAGES ||
        vmp->vm_slot<NR_BOOT_MODULES || vmp->vm_slot>=NR_PROCS || vmp->vm_boot ||
        !(vmp->vm_flags&VMF_INUSE) || vmp->vm_pt.state!=PT64_VM_SEALED ||
        (vmp!=&vmproc[vmp->vm_slot] &&
         vmp!=pt_native_retired_metadata_at(vmp->vm_slot))) return EINVAL;

    /* A NULL buffer requests only a validated count. Validate completely
     * before writing records; both passes run in the serialized VM loop
     * without callbacks, allocation or kernel calls. */
    size_t used=0;
    for (int pass=0;pass<(refs ? 2 : 1);++pass) {
        region_avl entries=vmp->vm_regions_avl;
        region_iter it;
        struct vir_region *vr;
        vir_bytes previous_end=0;
        used=0;
        region_start_iter_least(&entries,&it);
        while ((vr=region_get_iter(&it))) {
            if (vr->def_memtype==&mem_type_mappedfile) {
                const struct fdref *file=vr->param.file.fdref;
                if (vr->parent!=vmp || vr->flags || !vr->length ||
                    vr->length%VM_PAGE_SIZE || vr->vaddr%VM_PAGE_SIZE ||
                    vr->vaddr<MINIX_AMD64_USER_ANON_BASE ||
                    vr->vaddr>=MINIX_AMD64_USER_ANON_END ||
                    vr->length>MINIX_AMD64_USER_ANON_END-vr->vaddr ||
                    vr->vaddr<previous_end || !vr->param.file.inited ||
                    vr->param.file.clearend || !file || file->fd<0 ||
                    file->refcount<=0 || !file->close_request ||
                    file->dev==NO_DEV || file->ino==VMC_NO_INODE ||
                    vr->param.file.offset%VM_PAGE_SIZE ||
                    vr->param.file.offset>INT64_MAX ||
                    vr->length>(u64_t)INT64_MAX-vr->param.file.offset)
                    return ENOTSUP;
                previous_end=vr->vaddr+vr->length;
                for (vir_bytes off=0;off<vr->length;off+=VM_PAGE_SIZE) {
                    if (used>=capacity) return E2BIG;
                    struct vm_native_borrowed_file_ref ref;
                    int status=native_borrowed_file_slot(vr,off,&ref);
                    if (status!=OK) return status;
                    if (pass) refs[used]=ref;
                    ++used;
                }
            }
            region_incr_iter(&it);
        }
    }
    *count=used;
    return OK;
}

/* Capture a complete ordinary metadata predecessor before any transfer of
 * ownership. The old exclusive inventory remains the only admission path.
 * Pinned entries are matched to the caller's construction inventory; file
 * holes never own physical memory. This performs no kernel operations. */
int map_native_predecessor_inventory(const struct vmproc *vmp,
    const struct vm_pt64_user_page *pinned_pages,size_t pinned_count,
    struct vm_native_predecessor_page *out,size_t *count,size_t capacity)
{
    static struct vm_native_predecessor_page observed[PT64_BOOT_BIND_PAGES];
    if (!vmp || !pinned_pages || !pinned_count || !count ||
        pinned_count>PT64_BOOT_BIND_PAGES || capacity>PT64_BOOT_BIND_PAGES ||
        vmp->vm_slot<NR_BOOT_MODULES || vmp->vm_slot>=NR_PROCS || vmp->vm_boot ||
        !(vmp->vm_flags&VMF_INUSE) || vmp->vm_pt.state!=PT64_VM_SEALED ||
        (vmp!=&vmproc[vmp->vm_slot] &&
         vmp!=pt_native_retired_metadata_at(vmp->vm_slot))) return EINVAL;
    if (!native_region_pages_valid(pinned_pages,pinned_count)) return EFAULT;
    region_avl entries=vmp->vm_regions_avl;
    region_iter it;
    struct vir_region *vr;
    size_t used=0,pinned=0,resident=0;
    vir_bytes previous_end=0;
    region_start_iter_least(&entries,&it);
    while ((vr=region_get_iter(&it))) {
        int file=vr->def_memtype==&mem_type_mappedfile;
        int anon=vr->def_memtype==&mem_type_anon;
        if (vr->parent!=vmp || !vr->length || vr->length%VM_PAGE_SIZE ||
            !vr->vaddr || vr->vaddr%VM_PAGE_SIZE || vr->vaddr<previous_end ||
            vr->vaddr>=kernel_boot_info.user_end ||
            vr->length>kernel_boot_info.user_end-vr->vaddr) return EFAULT;
        previous_end=vr->vaddr+vr->length;
        if (anon || file) {
            if (vr->vaddr<MINIX_AMD64_USER_ANON_BASE ||
                vr->vaddr>=MINIX_AMD64_USER_ANON_END ||
                vr->length>MINIX_AMD64_USER_ANON_END-vr->vaddr) return EFAULT;
        } else if (vr->def_memtype!=&boot_pinned_type) return ENOTSUP;
        if (anon && vr->flags!=(VR_ANON|VR_WRITABLE)) return ENOTSUP;
        if (file) {
            const struct fdref *fd=vr->param.file.fdref;
            if ((vr->flags!=0 && vr->flags!=VR_WRITABLE) ||
                !vr->param.file.inited || vr->param.file.clearend ||
                !fd || fd->fd<0 || fd->refcount<=0 || !fd->close_request ||
                fd->dev==NO_DEV || fd->ino==VMC_NO_INODE ||
                vr->param.file.offset%VM_PAGE_SIZE ||
                vr->param.file.offset>INT64_MAX ||
                vr->length>(u64_t)INT64_MAX-vr->param.file.offset)
                return ENOTSUP;
        }
        for (vir_bytes off=0;off<vr->length;off+=VM_PAGE_SIZE) {
            const struct phys_region *pr=physblock_get(vr,off);
            if (!pr && anon) continue;
            if (used>=capacity) return E2BIG;
            struct vm_native_predecessor_page page={.va=vr->vaddr+off};
            if (file) {
                page.dev=vr->param.file.fdref->dev;
                page.ino=vr->param.file.fdref->ino;
                page.file_offset=vr->param.file.offset+off;
                if (pr && pr->memtype==&mem_type_anon) {
                    if (vr->flags!=VR_WRITABLE || !pb_exclusive_mapping(pr) ||
                        pr->ph->flags || pr->parent!=vr || pr->offset!=off)
                        return EFAULT;
                    page.kind=VM_NATIVE_PREDECESSOR_PRIVATE_COW;
                    page.phys=pr->ph->phys;
                    page.prot=VM_PT64_USER|VM_PT64_WRITE;
                } else {
                    struct vm_native_borrowed_file_ref ref;
                    int r=native_borrowed_file_slot(vr,off,&ref);
                    if (r!=OK) return r;
                    if (ref.kind==VM_NATIVE_BORROWED_RESIDENT) {
                        page.kind=VM_NATIVE_PREDECESSOR_BORROWED;
                        page.phys=ref.block->phys;
                        page.prot=VM_PT64_USER;
                    } else {
                        page.kind=VM_NATIVE_PREDECESSOR_FILE_HOLE;
                    }
                }
            } else {
                if (!pb_exclusive_mapping(pr) || pr->ph->flags ||
                    pr->parent!=vr || pr->offset!=off ||
                    pr->memtype!=vr->def_memtype) return EFAULT;
                page.phys=pr->ph->phys;
                if (anon) {
                    page.kind=VM_NATIVE_PREDECESSOR_ANON;
                    page.prot=VM_PT64_USER|VM_PT64_WRITE;
                } else {
                    if (pinned>=pinned_count || pinned_pages[pinned].va!=page.va ||
                        pinned_pages[pinned].phys!=page.phys ||
                        !boot_pinned_region_flags_match(vmp,vr,pinned_pages[pinned].prot))
                        return EFAULT;
                    page.kind=VM_NATIVE_PREDECESSOR_PINNED;
                    page.prot=pinned_pages[pinned++].prot;
                }
            }
            if (page.kind!=VM_NATIVE_PREDECESSOR_FILE_HOLE) {
                if (!page.phys || page.phys>=MINIX_AMD64_BOOT_ALLOC_LIMIT ||
                    page.phys%VM_PAGE_SIZE) return EFAULT;
                ++resident;
                for (size_t j=0;j<used;++j) {
                    const struct vm_native_predecessor_page *prior=&observed[j];
                    if (prior->phys!=page.phys) continue;
                    if (page.kind!=VM_NATIVE_PREDECESSOR_BORROWED ||
                        prior->kind!=VM_NATIVE_PREDECESSOR_BORROWED ||
                        prior->dev!=page.dev || prior->ino!=page.ino ||
                        prior->file_offset!=page.file_offset) return EFAULT;
                }
            }
            observed[used++]=page;
        }
        region_incr_iter(&it);
    }
    if (pinned!=pinned_count || resident*VM_PAGE_SIZE!=vmp->vm_total)
        return EFAULT;
    if (out) memcpy(out,observed,used*sizeof(*out));
    *count=used;
    return OK;
}

/* The sealed construction tree covers the ELF, heap and stack. Later
 * anonymous mappings exist only in the live kernel root and VM regions.
 * Merge these inventories in VA order. The kernel independently compares
 * every copied VA and protection to its live snapshot before publication. */
static int map_native_region_inventory(struct vmproc *vmp,
    struct vm_pt64_user_page *pages, size_t *count, size_t capacity,
    int check_active, int allow_anon)
{
    static struct vm_pt64_user_page merged[PT64_BOOT_BIND_PAGES];
    if (!vmp || !pages || !count || !*count || *count>capacity ||
        capacity>PT64_BOOT_BIND_PAGES || vmp->vm_pt.state!=PT64_VM_SEALED)
        return EINVAL;
    /* Ordinary native fork/exec/exit preflight now observes borrowed
     * file slots separately. The exclusive inventory still refuses any
     * such region until the kernel lifecycle is independently qualified. */
    if (vmp->vm_slot>=NR_BOOT_MODULES && vmp->vm_slot<NR_PROCS && !vmp->vm_boot) {
        size_t borrowed;
        int r=map_native_borrowed_file_inventory(vmp,NULL,&borrowed,
            PT64_BOOT_BIND_PAGES);
        if (r!=OK) return r;
        if (borrowed) return ENOTSUP;
    }
    const int rs = vmp==&vmproc[RS_PROC_NR];
    const vir_bytes base = rs ? MINIX_AMD64_BOOT_ANON_BASE : MINIX_AMD64_USER_ANON_BASE;
    const vir_bytes limit = rs ? MINIX_AMD64_BOOT_ANON_END : MINIX_AMD64_USER_ANON_END;
    if (rs && (!check_active || !vm_native_rs_image(vmp))) return EINVAL;
    size_t pinned=0, used=0;
    vir_bytes previous_end=0;
    region_iter it;
    struct vir_region *vr;
    region_start_iter_least(&vmp->vm_regions_avl,&it);
    while ((vr=region_get_iter(&it))) {
        int anon=vr->def_memtype==&mem_type_anon;
        if (vr->parent!=vmp || !vr->length || vr->length%VM_PAGE_SIZE ||
            !vr->vaddr || vr->vaddr%VM_PAGE_SIZE || vr->vaddr<previous_end ||
            vr->vaddr>=kernel_boot_info.user_end ||
            vr->length>kernel_boot_info.user_end-vr->vaddr) return EFAULT;
        previous_end=vr->vaddr+vr->length;
        if (anon) {
            if (!allow_anon || vr->flags!=(VR_ANON|VR_WRITABLE) ||
                vr->vaddr<base || vr->vaddr>=limit ||
                vr->length>limit-vr->vaddr) return EFAULT;
        } else if (vr->def_memtype!=&boot_pinned_type) return ENOTSUP;
        for (vir_bytes off=0;off<vr->length;off+=VM_PAGE_SIZE) {
            struct phys_region *pr=physblock_get(vr,off);
            vir_bytes va=vr->vaddr+off;
            if (!pr && anon && native_anon_holes_allowed(vmp)) {
                /* A stable hole owns no frame. A live leaf without a
                 * matching metadata owner must not be silently omitted. */
                if (check_active && pt_checkrange(&vmp->vm_pt,va,VM_PAGE_SIZE,0)!=EFAULT)
                    return EFAULT;
                continue;
            }
            if (used>=capacity || !pb_exclusive_mapping(pr) || pr->parent!=vr ||
                pr->offset!=off || pr->memtype!=vr->def_memtype ||
                !pr->ph->phys || pr->ph->phys>=MINIX_AMD64_BOOT_ALLOC_LIMIT ||
                pr->ph->phys%VM_PAGE_SIZE || (used && merged[used-1].va>=va))
                return EFAULT;
            unsigned prot=VM_PT64_USER|VM_PT64_WRITE;
            if (!anon) {
                if (pinned>=*count || pages[pinned].va!=va ||
                    pages[pinned].phys!=pr->ph->phys ||
                    !boot_pinned_region_flags_match(vmp,vr,pages[pinned].prot)) return EFAULT;
                prot=pages[pinned++].prot;
            }
            for (size_t j=0;j<used;++j)
                if (merged[j].phys==pr->ph->phys) return EFAULT;
            if (check_active && (pt_checkrange(&vmp->vm_pt,va,VM_PAGE_SIZE,0)!=OK ||
                pt_checkrange(&vmp->vm_pt,va,VM_PAGE_SIZE,1)!=
                    ((prot&VM_PT64_WRITE) ? OK : EACCES))) return EFAULT;
            merged[used++]=(struct vm_pt64_user_page){va,pr->ph->phys,prot};
        }
        region_incr_iter(&it);
    }
    if (pinned!=*count || used*VM_PAGE_SIZE!=vmp->vm_total) return EFAULT;
    memcpy(pages,merged,used*sizeof(*pages));
    *count=used;
    return OK;
}

int map_exec_fork_inventory(struct vmproc *vmp, struct vm_pt64_user_page *pages,
    size_t *count, size_t capacity)
{
    if (!vm_native_user_anon_owner(vmp) && !vm_native_rs_image(vmp)) return EINVAL;
    /* Check ordinary borrowed references while the original root is live.
     * The exclusive inventory still refuses any file slot. */
    if (vmp->vm_slot>=NR_BOOT_MODULES) {
        int r=pt_verify_native_borrowed_inventory(vmp);
        if (r!=OK) return r;
    }
    return map_native_region_inventory(vmp,pages,count,capacity,1,1);
}

/* Internal metadata preflight for an image already detached by the
 * kernel. The caller separately proves retirement before freeing. */
int map_retired_exec_inventory(struct vmproc *vmp,
    struct vm_pt64_user_page *pages,size_t *count,size_t capacity,int allow_anon)
{
    return map_native_region_inventory(vmp,pages,count,capacity,0,allow_anon);
}

int map_boot_regions_check(struct vmproc *vmp,
    const struct vm_pt64_user_page *pages, size_t count)
{
    if (!vmp || (vmp!=&vmproc[INIT_PROC_NR] && !vm_native_rs_image(vmp) &&
        (vmp->vm_slot<NR_BOOT_MODULES ||
        vmp->vm_slot>=NR_PROCS || vmp!=&vmproc[vmp->vm_slot] || vmp->vm_boot)) || !pages || !count ||
        count>PT64_BOOT_BIND_PAGES || vmp->vm_pt.state!=PT64_VM_SEALED ||
        vmp->vm_total!=count*VM_PAGE_SIZE) return EINVAL;
    size_t i=0, regions=0;
    region_iter it;
    struct vir_region *vr;
    region_start_iter_least(&vmp->vm_regions_avl,&it);
    while ((vr=region_get_iter(&it))) {
        if (i>=count || vr->vaddr!=pages[i].va ||
            vr->def_memtype!=&boot_pinned_type || vr->parent!=vmp ||
            !vr->length || vr->length%VM_PAGE_SIZE ||
            vr->length/VM_PAGE_SIZE>count-i) return EFAULT;
        for (vir_bytes off=0;off<vr->length;off+=VM_PAGE_SIZE,++i) {
            struct phys_region *pr=physblock_get(vr,off);
            if (!pb_exclusive_mapping(pr) || pr->parent!=vr ||
                pr->memtype!=&boot_pinned_type ||
                vr->vaddr+off!=pages[i].va || pr->ph->phys!=pages[i].phys ||
                !boot_pinned_region_flags_match(vmp,vr,pages[i].prot) ||
                pt_checkrange(&vmp->vm_pt,pages[i].va,VM_PAGE_SIZE,0)!=OK ||
                pt_checkrange(&vmp->vm_pt,pages[i].va,VM_PAGE_SIZE,1)!=
                    ((pages[i].prot&VM_PT64_WRITE) ? OK : EACCES)) return EFAULT;
        }
        ++regions;
        region_incr_iter(&it);
    }
    if (i!=count || !regions) return EFAULT;
    if (vmp==&vmproc[RS_PROC_NR]) printf("VM: native RS region inventory verified (%u pages, %u regions)\n",
        (unsigned)count,(unsigned)regions);
    if (vmp==&vmproc[INIT_PROC_NR]) printf("VM: native INIT region inventory verified (%u pages, %u regions)\n",
        (unsigned)count,(unsigned)regions);
    return OK;
}
#endif
struct vir_region *map_page_region(struct vmproc *vmp, vir_bytes minv,
	vir_bytes maxv, vir_bytes length, u32_t flags, int mapflags,
	mem_type_t *memtype)
{
	struct vir_region *newregion;
	vir_bytes startv;

	assert(!(length % VM_PAGE_SIZE));

	SANITYCHECK(SCL_FUNCTIONS);

	startv = region_find_slot(vmp, minv, maxv, length);
	if (startv == SLOT_FAIL)
		return NULL;

	/* Now we want a new region. */
	if(!(newregion = region_new(vmp, startv, length, flags, memtype))) {
		printf("VM: map_page_region: allocating region failed\n");
		return NULL;
	}

	/* If a new event is specified, invoke it. */
	if(newregion->def_memtype->ev_new) {
		if(newregion->def_memtype->ev_new(newregion) != OK) {
			/* ev_new will have freed and removed the region */
			return NULL;
		}
	}

	if(mapflags & MF_PREALLOC) {
		if(map_handle_memory(vmp, newregion, 0, length, 1,
			NULL, 0, 0) != OK) {
			printf("VM: map_page_region: prealloc failed\n");
#if defined(__x86_64__) && defined(__LP64__)
			/* Active mappings may already have been made during
			 * partial preallocation. Detach first, then free. */
			if (vmp->vm_pt.state==PT64_VM_SEALED &&
			    pt_writemap(vmp,&vmp->vm_pt,startv,MAP_NONE,
			        length,0,WMF_OVERWRITE)!=OK)
				panic("VM: sealed prealloc rollback");
#endif
			map_free(newregion);
			return NULL;
		}
	}

	/* Pre-allocations should be uninitialized, but after that it's a
	 * different story.
	 */
	USE(newregion, newregion->flags &= ~VR_UNINITIALIZED;);

	/* Link it. */
	region_insert(&vmp->vm_regions_avl, newregion);

#if SANITYCHECKS
	assert(startv == newregion->vaddr);
	{
		struct vir_region *nextvr;
		if((nextvr = getnextvr(newregion))) {
			assert(newregion->vaddr < nextvr->vaddr);
		}
	}
#endif

	SANITYCHECK(SCL_FUNCTIONS);

	return newregion;
}

/*===========================================================================*
 *				map_subfree				     *
 *===========================================================================*/
static int map_subfree(struct vir_region *region, 
	vir_bytes start, vir_bytes len)
{
	struct phys_region *pr;
	vir_bytes end = start+len;
	vir_bytes voffset;

#if SANITYCHECKS
	SLABSANE(region);
	for(voffset = 0; voffset < region->length;
		voffset += VM_PAGE_SIZE) {
		struct phys_region *others;
		struct phys_block *pb;

		if(!(pr = physblock_get(region, voffset)))
			continue;

		pb = pr->ph;

		for(others = pb->firstregion; others;
			others = others->next_ph_list) {
			assert(others->ph == pb);
		}
	}
#endif

	for(voffset = start; voffset < end; voffset+=VM_PAGE_SIZE) {
		if(!(pr = physblock_get(region, voffset)))
			continue;
		assert(pr->offset >= start);
		assert(pr->offset < end);
		pb_unreferenced(region, pr, 1);
		SLABFREE(pr);
	}

	return OK;
}

/*===========================================================================*
 *				map_free				     *
 *===========================================================================*/
/* Split candidates own page references immediately, but acquire their
 * memory-type resources only when ev_split commits both halves. */
static int free_region(struct vir_region *region, int initialized)
{
	int r;

	if((r=map_subfree(region, 0, region->length)) != OK) {
		printf("%d\n", __LINE__);
		return r;
	}

	if(initialized && region->def_memtype->ev_delete)
		region->def_memtype->ev_delete(region);
	free(region->physblocks);
	region->physblocks = NULL;
	SLABFREE(region);

	return OK;
}

int map_free(struct vir_region *region)
{
	return free_region(region, 1);
}

/* The descriptor could not be adopted. This newly inserted region
 * has never had any physical page or memory-type resource, so do not
 * touch the page table or run the mapped-file destructor. */
void map_discard_unbacked_file_region(struct vir_region *region)
{
	assert(region && region->def_memtype == &mem_type_mappedfile &&
	    !region->param.file.inited);
	for (vir_bytes off=0; off<region->length; off+=VM_PAGE_SIZE)
		assert(!physblock_get(region, off));
	region_remove(&region->parent->vm_regions_avl, region->vaddr);
	if (free_region(region, 0)!=OK)
		panic("VM: unbacked file region rollback");
}

/* A completed, unsuccessful file read leaves no backing page. Drop its
 * empty slot through the normal region-reference destructor. Keep resident
 * pages and the file reference itself: another access may retry normally. */
void map_discard_file_placeholder(struct vir_region *region, vir_bytes offset)
{
	struct phys_region *pr;

	if (!region || region->def_memtype != &mem_type_mappedfile ||
	    offset >= region->length)
		return;
	offset -= offset % VM_PAGE_SIZE;
	pr = physblock_get(region, offset);
	if (!pr || pr->memtype != &mem_type_mappedfile ||
	    pr->ph->phys != MAP_NONE)
		return;
	pb_unreferenced(region, pr, 1);
	SLABFREE(pr);
}

/*========================================================================*
 *				map_free_proc				  *
 *========================================================================*/
int map_free_proc(struct vmproc *vmp)
{
	struct vir_region *r;

	while((r = region_search_root(&vmp->vm_regions_avl))) {
		SANITYCHECK(SCL_DETAIL);
#if SANITYCHECKS
		nocheck++;
#endif
		region_remove(&vmp->vm_regions_avl, r->vaddr); /* For sanity checks. */
		map_free(r);
#if SANITYCHECKS
		nocheck--;
#endif
		SANITYCHECK(SCL_DETAIL);
	}

	region_init(&vmp->vm_regions_avl);

	SANITYCHECK(SCL_FUNCTIONS);

	return OK;
}

/*===========================================================================*
 *				map_lookup				     *
 *===========================================================================*/
struct vir_region *map_lookup(struct vmproc *vmp,
	vir_bytes offset, struct phys_region **physr)
{
	struct vir_region *r;

	SANITYCHECK(SCL_FUNCTIONS);

#if SANITYCHECKS
	if(!region_search_root(&vmp->vm_regions_avl))
		panic("process has no regions: %d", vmp->vm_endpoint);
#endif

	if((r = region_search(&vmp->vm_regions_avl, offset, AVL_LESS_EQUAL))) {
		vir_bytes ph;
		if(offset >= r->vaddr && offset < r->vaddr + r->length) {
			ph = offset - r->vaddr;
			if(physr) {
				*physr = physblock_get(r, ph);
				if(*physr) assert((*physr)->offset == ph);
			}
			return r;
		}
	}

	SANITYCHECK(SCL_FUNCTIONS);

	return NULL;
}

u32_t vrallocflags(u32_t flags)
{
	u32_t allocflags = 0;

	if(flags & VR_PHYS64K)
		allocflags |= PAF_ALIGN64K;
	if(flags & VR_LOWER16MB)
		allocflags |= PAF_LOWER16MB;
	if(flags & VR_LOWER1MB)
		allocflags |= PAF_LOWER1MB;
	if(!(flags & VR_UNINITIALIZED))
		allocflags |= PAF_CLEAR;

	return allocflags;
}

/*===========================================================================*
 *				map_pf			     *
 *===========================================================================*/
int map_pf(struct vmproc *vmp,
	struct vir_region *region,
	vir_bytes offset,
	int write,
	vfs_callback_t pf_callback,
	void *state,
	int len,
	int *io)
{
	struct phys_region *ph;
	int r = OK;
#if defined(__x86_64__) && defined(__LP64__)
	if (region->flags&VR_BOOT_GUARD) return EFAULT;
#endif

	offset -= offset % VM_PAGE_SIZE;

/*	assert(offset >= 0); */ /* always true */
	assert(offset < region->length);

	assert(!(region->vaddr % VM_PAGE_SIZE));
	assert(!(write && !(region->flags & VR_WRITABLE)));

	SANITYCHECK(SCL_FUNCTIONS);

	ph=physblock_get(region,offset);
	/* A resident leaf may already be visible. A failed COW must never
	 * remove its region reference or recycle its frame. */
	int had_resident = ph && ph->ph->phys != MAP_NONE;
#if defined(__x86_64__) && defined(__LP64__)
	/* The initial VM's private anonymous active-root map operation is
	 * transactional: it installs a missing leaf or leaves it absent.
	 * A resident private reference is already writable; do not allocate
	 * or re-publish it when an ordinary memory check visits it again. */
	int native_anon=region->parent==vmp &&
	    vmp->vm_pt.state==PT64_VM_SEALED &&
	    region->def_memtype==&mem_type_anon &&
	    region->flags==(VR_ANON|VR_WRITABLE);
	if (native_anon && ph) {
		if (!pb_exclusive_mapping(ph) || ph->parent!=region ||
		    ph->offset!=offset || ph->memtype!=&mem_type_anon)
			return EFAULT;
		if (ph->ph->phys!=MAP_NONE)
			return pt_checkrange(&vmp->vm_pt,region->vaddr+offset,VM_PAGE_SIZE,1);
	}
#endif
	if(!ph) {
		struct phys_block *pb;

		/* New block. */

		if(!(pb = pb_new(MAP_NONE))) {
			printf("map_pf: pb_new failed\n");
			return ENOMEM;
		}

		if(!(ph = pb_reference(pb, offset, region,
			region->def_memtype))) {
			printf("map_pf: pb_reference failed\n");
			pb_free(pb);
			return ENOMEM;
		}	
	}

	assert(ph);
	assert(ph->ph);

	/* If we're writing and the block is already
	 * writable, nothing to do.
	 */

	assert(ph->memtype->writable);

	if(!write || !ph->memtype->writable(ph)) {
		assert(ph->memtype->ev_pagefault);
		assert(ph->ph);

		if((r = ph->memtype->ev_pagefault(vmp,
			region, ph, write, pf_callback, state, len, io)) == SUSPEND) {
			return SUSPEND;
		}

		if(r == MAP_PF_PUBLISHED) {
			r = OK;
			goto published;
		}
		if(r != OK) {
			/* The candidate COW has not replaced a resident leaf.
			 * Only a previously absent slot may be discarded here. */
			if(!had_resident) {
				pb_unreferenced(region, ph, 1);
				SLABFREE(ph);
			}
			return r;
		}

		assert(ph);
		assert(ph->ph);
		assert(ph->ph->phys != MAP_NONE);
	}

	assert(ph->ph);
	assert(ph->ph->phys != MAP_NONE);

	if((r = map_ph_writept(vmp, region, ph)) != OK) {
		printf("map_pf: writept failed\n");
		if (!had_resident &&
		    (region->def_memtype == &mem_type_anon ||
		     region->def_memtype == &mem_type_mappedfile)) {
			/* Verify no effective leaf was installed before returning
			 * new anonymous or file backing to its owner. A resident
			 * predecessor must never be unwound here. */
			if (pt_checkrange(&vmp->vm_pt,region->vaddr+offset,
			    VM_PAGE_SIZE,0)!=EFAULT)
				panic("VM: private/file publication rollback");
			pb_unreferenced(region,ph,1);
			SLABFREE(ph);
		}
		return r;
	}

published:
	assert(ph && ph->ph && ph->ph->phys != MAP_NONE);
	SANITYCHECK(SCL_FUNCTIONS);

#if SANITYCHECKS
	if(OK != pt_checkrange(&vmp->vm_pt, region->vaddr+offset,
		VM_PAGE_SIZE, write)) {
		panic("map_pf: pt_checkrange failed: %d", r);
	}
#endif	

	return r;
}

int map_handle_memory(struct vmproc *vmp,
	struct vir_region *region, vir_bytes start_offset, vir_bytes length,
	int write, vfs_callback_t cb, void *state, int statelen)
{
	vir_bytes offset, lim;
	int r;
	int io = 0;

	assert(length > 0);
	lim = start_offset + length;
	assert(lim > start_offset);

	for(offset = start_offset; offset < lim; offset += VM_PAGE_SIZE)
		if((r = map_pf(vmp, region, offset, write,
		   cb, state, statelen, &io)) != OK)
			return r;

	return OK;
}

/*===========================================================================*
 *				map_pin_memory      			     *
 *===========================================================================*/
int map_pin_memory(struct vmproc *vmp)
{
	struct vir_region *vr;
	int r;
	region_iter iter;
	region_start_iter_least(&vmp->vm_regions_avl, &iter);
	/* Scan all memory regions. */
	pt_assert(&vmp->vm_pt);
	while((vr = region_get_iter(&iter))) {
		/* Make sure region is mapped to physical memory and writable.*/
		r = map_handle_memory(vmp, vr, 0, vr->length, 1, NULL, 0, 0);
		if(r != OK) {
		    panic("map_pin_memory: map_handle_memory failed: %d", r);
		}
		region_incr_iter(&iter);
	}
	pt_assert(&vmp->vm_pt);
	return OK;
}

/*===========================================================================*
 *				map_copy_region			     	*
 *===========================================================================*/
struct vir_region *map_copy_region(struct vmproc *vmp, struct vir_region *vr)
{
	/* map_copy_region creates a complete copy of the vir_region
	 * data structure, linking in the same phys_blocks directly,
	 * but all in limbo, i.e., the caller has to link the vir_region
	 * to a process. Therefore it doesn't increase the refcount in
	 * the phys_block; the caller has to do this once it's linked.
	 * The reason for this is to keep the sanity checks working
	 * within this function.
	 */
	struct vir_region *newvr;
	struct phys_region *ph;
	int r;
#if SANITYCHECKS
	unsigned int cr;
	cr = physregions(vr);
#endif
	vir_bytes p;

	if(!(newvr = region_new(vr->parent, vr->vaddr, vr->length, vr->flags, vr->def_memtype)))
		return NULL;

	USE(newvr, newvr->parent = vmp;);

	if(vr->def_memtype->ev_copy && (r=vr->def_memtype->ev_copy(vr, newvr)) != OK) {
		map_free(newvr);
		printf("VM: memtype-specific copy failed (%d)\n", r);
		return NULL;
	}

	for(p = 0; p < phys_slot(vr->length); p++) {
		struct phys_region *newph;

		if(!(ph = physblock_get(vr, p*VM_PAGE_SIZE))) continue;
		/* A private file page may already have anonymous COW backing.
		 * Keep its actual page type, independently of the region's
		 * file descriptor and default page-fault type. */
		newph = pb_reference(ph->ph, ph->offset, newvr,
			ph->memtype);

		if(!newph) { map_free(newvr); return NULL; }

		if(ph->memtype->ev_reference)
			ph->memtype->ev_reference(ph, newph);

#if SANITYCHECKS
		USE(newph, newph->written = 0;);
		assert(physregions(vr) == cr);
#endif
	}

#if SANITYCHECKS
	assert(physregions(vr) == physregions(newvr));
#endif

	return newvr;
}

/*===========================================================================*
 *				copy_abs2region			     	*
 *===========================================================================*/
int copy_abs2region(phys_bytes absaddr, struct vir_region *destregion,
	phys_bytes offset, phys_bytes len)

{
	assert(destregion);
	assert(destregion->physblocks);
	while(len > 0) {
		phys_bytes sublen, suboffset;
		struct phys_region *ph;
		assert(destregion);
		assert(destregion->physblocks);
		if(!(ph = physblock_get(destregion, offset))) {
			printf("VM: copy_abs2region: no phys region found (1).\n");
			return EFAULT;
		}
		assert(ph->offset <= offset);
		if(ph->offset+VM_PAGE_SIZE <= offset) {
			printf("VM: copy_abs2region: no phys region found (2).\n");
			return EFAULT;
		}
		suboffset = offset - ph->offset;
		assert(suboffset < VM_PAGE_SIZE);
		sublen = len;
		if(sublen > VM_PAGE_SIZE - suboffset)
			sublen = VM_PAGE_SIZE - suboffset;
		assert(suboffset + sublen <= VM_PAGE_SIZE);
		if(ph->ph->refcount != 1) {
			printf("VM: copy_abs2region: refcount not 1.\n");
			return EFAULT;
		}

		if(sys_abscopy(absaddr, ph->ph->phys + suboffset, sublen) != OK) {
			printf("VM: copy_abs2region: abscopy failed.\n");
			return EFAULT;
		}
		absaddr += sublen;
		offset += sublen;
		len -= sublen;
	}

	return OK;
}

/*=========================================================================*
 *				map_writept				*
 *=========================================================================*/
int map_writept(struct vmproc *vmp)
{
	struct vir_region *vr;
	struct phys_region *ph;
	int r;
	region_iter v_iter;
	region_start_iter_least(&vmp->vm_regions_avl, &v_iter);

	while((vr = region_get_iter(&v_iter))) {
		vir_bytes p;
		for(p = 0; p < vr->length; p += VM_PAGE_SIZE) {
			if(!(ph = physblock_get(vr, p))) continue;

			if((r=map_ph_writept(vmp, vr, ph)) != OK) {
				printf("VM: map_writept: failed\n");
				return r;
			}
		}
		region_incr_iter(&v_iter);
	}

	return OK;
}

/*========================================================================*
 *			       map_proc_copy			     	  *
 *========================================================================*/
int map_proc_copy(struct vmproc *dst, struct vmproc *src)
{
/* Copy all the memory regions from the src process to the dst process. */
	region_init(&dst->vm_regions_avl);

	return map_proc_copy_range(dst, src, NULL, NULL);
}

/*========================================================================*
 *			     map_proc_copy_range			     	  *
 *========================================================================*/
int map_proc_copy_range(struct vmproc *dst, struct vmproc *src,
	struct vir_region *start_src_vr, struct vir_region *end_src_vr)
{
	struct vir_region *vr;
	region_iter v_iter;

	if(!start_src_vr)
		start_src_vr = region_search_least(&src->vm_regions_avl);
	if(!end_src_vr)
		end_src_vr = region_search_greatest(&src->vm_regions_avl);

	assert(start_src_vr && end_src_vr);
	assert(start_src_vr->parent == src);
	region_start_iter(&src->vm_regions_avl, &v_iter,
		start_src_vr->vaddr, AVL_EQUAL);
	assert(region_get_iter(&v_iter) == start_src_vr);

	/* Copy source regions into the destination. */

	SANITYCHECK(SCL_FUNCTIONS);

	while((vr = region_get_iter(&v_iter))) {
		struct vir_region *newvr;
		if(!(newvr = map_copy_region(dst, vr))) {
			map_free_proc(dst);
			return ENOMEM;
		}
		region_insert(&dst->vm_regions_avl, newvr);
		assert(vr->length == newvr->length);

#if SANITYCHECKS
	{
		vir_bytes vaddr;
		struct phys_region *orig_ph, *new_ph;
		assert(vr->physblocks != newvr->physblocks);
		for(vaddr = 0; vaddr < vr->length; vaddr += VM_PAGE_SIZE) {
			orig_ph = physblock_get(vr, vaddr);
			new_ph = physblock_get(newvr, vaddr);
			if(!orig_ph) { assert(!new_ph); continue;}
			assert(new_ph);
			assert(orig_ph != new_ph);
			assert(orig_ph->ph == new_ph->ph);
		}
	}
#endif
		if(vr == end_src_vr) {
			break;
		}
		region_incr_iter(&v_iter);
	}

	map_writept(src);
	map_writept(dst);

	SANITYCHECK(SCL_FUNCTIONS);
	return OK;
}

int map_region_extend_upto_v(struct vmproc *vmp, vir_bytes v)
{
	vir_bytes offset, limit, extralen;
	uint64_t rounded;
	struct vir_region *vr, *nextvr;
	struct phys_region **newpr;
	int newslots, prevslots, addedslots, r;

	if (!vm_checked_round_up(v, VM_PAGE_SIZE, (vir_bytes)-1, &rounded))
		return ENOMEM;
	offset = (vir_bytes)rounded;

	if(!(vr = region_search(&vmp->vm_regions_avl, offset, AVL_LESS))) {
		printf("VM: nothing to extend\n");
		return ENOMEM;
	}

	if(vr->vaddr + vr->length >= v) return OK;

	limit = vr->vaddr + vr->length;

	assert(vr->vaddr <= offset);
	newslots = phys_slot(offset - vr->vaddr);
	prevslots = phys_slot(vr->length);
	assert(newslots >= prevslots);
	addedslots = newslots - prevslots;
	extralen = offset - limit;
	assert(extralen > 0);

	nextvr = getnextvr(vr);
	if(nextvr && nextvr->vaddr < offset) {
		printf("VM: can't grow into next region\n");
		return ENOMEM;
	}

	if(!vr->def_memtype->ev_resize) {
		if(!map_page_region(vmp, limit, 0, extralen,
			VR_WRITABLE | VR_ANON,
			0, &mem_type_anon)) {
			printf("resize: couldn't put anon memory there\n");
			return ENOMEM;
		}
		return OK;
	}

	if(!(newpr = realloc(vr->physblocks,
		newslots * sizeof(struct phys_region *)))) {
		printf("VM: map_region_extend_upto_v: realloc failed\n");
		return ENOMEM;
	}

	vr->physblocks = newpr;
	memset(vr->physblocks + prevslots, 0,
		addedslots * sizeof(struct phys_region *));

	r = vr->def_memtype->ev_resize(vmp, vr, offset - vr->vaddr);

	return r;
}

/*========================================================================*
 *				map_unmap_region	     	  	*
 *========================================================================*/
int map_unmap_region(struct vmproc *vmp, struct vir_region *r,
	vir_bytes offset, vir_bytes len)
{
/* Shrink the region by 'len' bytes, from either end. Unreference
 * memory it used to reference if any.
 */
	vir_bytes regionstart;
	int freeslots;

	SANITYCHECK(SCL_FUNCTIONS);

	/* Only whole regions or prefixes/suffixes may reach this function.
	 * The caller splits interior holes before invoking it. */
	if (!vm_unmap_shape(r->length, offset, len, VM_PAGE_SIZE))
		return EINVAL;
	freeslots = phys_slot(len);
	regionstart = r->vaddr + offset;

	/* Preflight support without changing the backing-file offset.
	 * The infallible metadata callback runs only after detachment. */
	int prefix = offset == 0 && len < r->length;
	if (prefix && !r->def_memtype->ev_lowshrink)
		return EINVAL;

	/* A plain MAP_NONE clear does not allocate page tables. Remove
	 * mappings before freeing their underlying physical references. */
	if (pt_writemap(vmp, &vmp->vm_pt, regionstart,
	    MAP_NONE, len, 0, WMF_OVERWRITE) != OK)
		return ENOMEM;

	if (prefix)
		r->def_memtype->ev_lowshrink(r, len);
	else if (len < r->length && r->def_memtype->ev_highshrink)
		r->def_memtype->ev_highshrink(r, len);
	map_subfree(r, offset, len);

	/* if unmap was at start/end of this region, it actually shrinks */
	if(r->length == len) {
		/* Whole region disappears. Unlink and free it. */
		region_remove(&vmp->vm_regions_avl, r->vaddr);
		map_free(r);
	} else if(offset == 0) {
		struct phys_region *pr;
		vir_bytes voffset;
		int remslots;

		region_remove(&vmp->vm_regions_avl, r->vaddr);

		USE(r,
		r->vaddr += len;);

		/* Only the slots after the removed prefix are still valid. */
		remslots = phys_slot(r->length - len);

		region_insert(&vmp->vm_regions_avl, r);

		/* vaddr has increased; to make all the phys_regions
		 * point to the same addresses, make them shrink by the
		 * same amount.
		 */
		for(voffset = len; voffset < r->length;
			voffset += VM_PAGE_SIZE) {
			if(!(pr = physblock_get(r, voffset))) continue;
			assert(pr->offset >= offset);
			assert(pr->offset >= len);
			USE(pr, pr->offset -= len;);
		}
		if(remslots)
			memmove(r->physblocks, r->physblocks + freeslots,
				remslots * sizeof(*r->physblocks));
		/* Clear the vacated slots; they no longer own references. */
		memset(r->physblocks + remslots, 0,
			freeslots * sizeof(*r->physblocks));
		USE(r, r->length -= len;);
	} else if(offset + len == r->length) {
		assert(len <= r->length);
		r->length -= len;
	}

	SANITYCHECK(SCL_DETAIL);

	SANITYCHECK(SCL_FUNCTIONS);

	return OK;
}

static int split_region(struct vmproc *vmp, struct vir_region *vr,
	struct vir_region **vr1, struct vir_region **vr2, vir_bytes split_len)
{
	struct vir_region *r1 = NULL, *r2 = NULL;
	vir_bytes rem_len = vr->length - split_len;
	vir_bytes voffset;

	assert(!(split_len % VM_PAGE_SIZE));
	assert(!(rem_len % VM_PAGE_SIZE));
	assert(!(vr->vaddr % VM_PAGE_SIZE));
	assert(!(vr->length % VM_PAGE_SIZE));

	if(!vr->def_memtype->ev_split) {
		printf("VM: split region not implemented for %s\n",
			vr->def_memtype->name);
		sys_diagctl_stacktrace(vmp->vm_endpoint);
		return EINVAL;
	}

	if(!(r1 = region_new(vmp, vr->vaddr, split_len, vr->flags,
		vr->def_memtype))) {
		goto bail;
	}

	if(!(r2 = region_new(vmp, vr->vaddr+split_len, rem_len, vr->flags,
		vr->def_memtype))) {
		goto bail;
	}

	for(voffset = 0; voffset < r1->length; voffset += VM_PAGE_SIZE) {
		struct phys_region *ph, *phn;
		if(!(ph = physblock_get(vr, voffset))) continue;
		if(!(phn = pb_reference(ph->ph, voffset, r1, ph->memtype)))
			goto bail;
	}

	for(voffset = 0; voffset < r2->length; voffset += VM_PAGE_SIZE) {
		struct phys_region *ph, *phn;
		if(!(ph = physblock_get(vr, split_len + voffset))) continue;
		if(!(phn = pb_reference(ph->ph, voffset, r2, ph->memtype)))
			goto bail;
	}

	vr->def_memtype->ev_split(vmp, vr, r1, r2);

	region_remove(&vmp->vm_regions_avl, vr->vaddr);
	map_free(vr);
	region_insert(&vmp->vm_regions_avl, r1);
	region_insert(&vmp->vm_regions_avl, r2);

	*vr1 = r1;
	*vr2 = r2;

	return OK;

  bail:
	if(r1) free_region(r1, 0);
	if(r2) free_region(r2, 0);

	printf("split_region: failed\n");

	return ENOMEM;
}

int map_unmap_range(struct vmproc *vmp, vir_bytes unmap_start, vir_bytes length)
{
	vir_bytes unmap_limit;
	uint64_t base, rounded;
	region_iter v_iter;
	struct vir_region *vr, *nextvr;

	if (!vm_checked_page_range(unmap_start, length, VM_PAGE_SIZE,
	    (vir_bytes)-1, &base, &rounded))
		return EINVAL;
	unmap_start = (vir_bytes)base;
	length = (vir_bytes)rounded;
	unmap_limit = unmap_start + length;

	region_start_iter(&vmp->vm_regions_avl, &v_iter, unmap_start, AVL_LESS_EQUAL);

	if(!(vr = region_get_iter(&v_iter))) {
		region_start_iter(&vmp->vm_regions_avl, &v_iter, unmap_start, AVL_GREATER);
		if(!(vr = region_get_iter(&v_iter))) {
			return OK;
		}
	}

	assert(vr);

	for(; vr && vr->vaddr < unmap_limit; vr = nextvr) {
		vir_bytes thislimit = vr->vaddr + vr->length;
		vir_bytes this_unmap_start, this_unmap_limit;
		vir_bytes remainlen;
		int r;

		region_incr_iter(&v_iter);
		nextvr = region_get_iter(&v_iter);

		assert(thislimit > vr->vaddr);

		this_unmap_start = MAX(unmap_start, vr->vaddr);
		this_unmap_limit = MIN(unmap_limit, thislimit);

		if(this_unmap_start >= this_unmap_limit) continue;

		if(this_unmap_start > vr->vaddr && this_unmap_limit < thislimit) {
			struct vir_region *vr1, *vr2;
			vir_bytes split_len = this_unmap_limit - vr->vaddr;
			assert(split_len > 0);
			assert(split_len < vr->length);
			if((r=split_region(vmp, vr, &vr1, &vr2, split_len)) != OK) {
				printf("VM: unmap split failed\n");
				return r;
			}
			vr = vr1;
			thislimit = vr->vaddr + vr->length;
		}

		remainlen = this_unmap_limit - vr->vaddr;

		assert(this_unmap_start >= vr->vaddr);
		assert(this_unmap_limit <= thislimit);
		assert(remainlen > 0);

		r = map_unmap_region(vmp, vr, this_unmap_start - vr->vaddr,
			this_unmap_limit - this_unmap_start);

		if(r != OK) {
			printf("map_unmap_range: map_unmap_region failed\n");
			return r;
		}

		if(nextvr) {
			region_start_iter(&vmp->vm_regions_avl, &v_iter, nextvr->vaddr, AVL_EQUAL);
			assert(region_get_iter(&v_iter) == nextvr);
		}
	}

	return OK;

}

/*========================================================================*
 *			  map_region_lookup_type			  *
 *========================================================================*/
struct vir_region* map_region_lookup_type(struct vmproc *vmp, u32_t type)
{
	struct vir_region *vr;
	struct phys_region *pr;
	vir_bytes used = 0, weighted = 0;
	region_iter v_iter;
	region_start_iter_least(&vmp->vm_regions_avl, &v_iter);

	while((vr = region_get_iter(&v_iter))) {
		region_incr_iter(&v_iter);
		if(vr->flags & type)
			return vr;
	}

	return NULL;
}

/*========================================================================*
 *				map_get_phys				  *
 *========================================================================*/
int map_get_phys(struct vmproc *vmp, vir_bytes addr, phys_bytes *r)
{
	struct vir_region *vr;

	if (!(vr = map_lookup(vmp, addr, NULL)) ||
		(vr->vaddr != addr))
		return EINVAL;

	if (!vr->def_memtype->regionid)
		return EINVAL;

	if(r)
		*r = vr->def_memtype->regionid(vr);

	return OK;
}

/*========================================================================*
 *				map_get_ref				  *
 *========================================================================*/
int map_get_ref(struct vmproc *vmp, vir_bytes addr, u8_t *cnt)
{
	struct vir_region *vr;

	if (!(vr = map_lookup(vmp, addr, NULL)) ||
		(vr->vaddr != addr) || !vr->def_memtype->refcount)
		return EINVAL;

	if (cnt)
		*cnt = vr->def_memtype->refcount(vr);

	return OK;
}

void get_usage_info_kernel(struct vm_usage_info *vui)
{
	memset(vui, 0, sizeof(*vui));
	vui->vui_total = kernel_boot_info.kernel_allocated_bytes +
		kernel_boot_info.kernel_allocated_bytes_dynamic;
	/* All of the kernel's pages are actually mapped in. */
	vui->vui_virtual = vui->vui_mvirtual = vui->vui_total;
}

static void get_usage_info_vm(struct vm_usage_info *vui)
{
	memset(vui, 0, sizeof(*vui));
	vui->vui_total = kernel_boot_info.vm_allocated_bytes +
		get_vm_self_pages() * VM_PAGE_SIZE;
	/* All of VM's pages are actually mapped in. */
	vui->vui_virtual = vui->vui_mvirtual = vui->vui_total;
}

/*
 * Return whether the given region is for the associated process's stack.
 * Unfortunately, we do not actually have this information: in most cases, VM
 * is not responsible for actually setting up the stack in the first place.
 * Fortunately, this is only for statistical purposes, so we can get away with
 * guess work.  However, it is certainly not accurate in the light of userspace
 * thread stacks, or if the process is messing with its stack in any way, or if
 * (currently) VFS decides to put the stack elsewhere, etcetera.
 */
static int
is_stack_region(struct vir_region * vr)
{

	return (vr->vaddr == VM_STACKTOP - DEFAULT_STACK_LIMIT &&
	    vr->length == DEFAULT_STACK_LIMIT);
}

/*========================================================================*
 *				get_usage_info				  *
 *========================================================================*/
void get_usage_info(struct vmproc *vmp, struct vm_usage_info *vui)
{
	struct vir_region *vr;
	struct phys_region *ph;
	region_iter v_iter;
	region_start_iter_least(&vmp->vm_regions_avl, &v_iter);
	vir_bytes voffset;

	memset(vui, 0, sizeof(*vui));

	if(vmp->vm_endpoint == VM_PROC_NR) {
		get_usage_info_vm(vui);
		return;
	}

	if(vmp->vm_endpoint < 0) {
		get_usage_info_kernel(vui);
		return;
	}

	while((vr = region_get_iter(&v_iter))) {
		vui->vui_virtual += vr->length;
		vui->vui_mvirtual += vr->length;
		for(voffset = 0; voffset < vr->length; voffset += VM_PAGE_SIZE) {
			if(!(ph = physblock_get(vr, voffset))) {
				/* mvirtual: discount unmapped stack pages. */
				if (is_stack_region(vr))
					vui->vui_mvirtual -= VM_PAGE_SIZE;
				continue;
			}
			/* All present pages are counted towards the total. */
			vui->vui_total += VM_PAGE_SIZE;

			if (ph->ph->refcount > 1) {
				/* Any page with a refcount > 1 is common. */
				vui->vui_common += VM_PAGE_SIZE;
	
				/* Any common, non-COW page is shared. */
				if (vr->flags & VR_SHARED)
					vui->vui_shared += VM_PAGE_SIZE;
			}
		}
		region_incr_iter(&v_iter);
	}

	/*
	 * Also include getrusage resource information, so that the MIB service
	 * need not make more than one call to VM for each process entry.
	 */
	vui->vui_maxrss = vmp->vm_total_max / 1024L;
	vui->vui_minflt = vmp->vm_minor_page_fault;
	vui->vui_majflt = vmp->vm_major_page_fault;
}

/*===========================================================================*
 *				get_region_info				     *
 *===========================================================================*/
int get_region_info(struct vmproc *vmp, struct vm_region_info *vri,
	int max, vir_bytes *nextp)
{
	struct vir_region *vr;
	vir_bytes next;
	int count;
	region_iter v_iter;

	next = *nextp;

	if (!max) return 0;

	region_start_iter(&vmp->vm_regions_avl, &v_iter, next, AVL_GREATER_EQUAL);
	if(!(vr = region_get_iter(&v_iter))) return 0;

	for(count = 0; (vr = region_get_iter(&v_iter)) && count < max;
	   region_incr_iter(&v_iter)) {
		struct phys_region *ph1 = NULL, *ph2 = NULL;
		vir_bytes voffset;

		/* where to start on next iteration, regardless of what we find now */
		next = vr->vaddr + vr->length;

		/* Report part of the region that's actually in use. */

		/* Get first and last phys_regions, if any */
		for(voffset = 0; voffset < vr->length; voffset += VM_PAGE_SIZE) {
			struct phys_region *ph;
			if(!(ph = physblock_get(vr, voffset))) continue;
			if(!ph1) ph1 = ph;
			ph2 = ph;
		}

		if(!ph1 || !ph2) {
			printf("skipping empty region 0x%lx-0x%lx\n",
				vr->vaddr, vr->vaddr+vr->length);
			continue;
		}

		/* Report start+length of region starting from lowest use. */
		vri->vri_addr = vr->vaddr + ph1->offset;
		vri->vri_prot = PROT_READ;
		vri->vri_length = ph2->offset + VM_PAGE_SIZE - ph1->offset;

		/* "AND" the provided protection with per-page protection. */
		if (vr->flags & VR_WRITABLE)
			vri->vri_prot |= PROT_WRITE;
		count++;
		vri++;
	}

	*nextp = next;
	return count;
}

/*========================================================================*
 *				regionprintstats			  *
 *========================================================================*/
void printregionstats(struct vmproc *vmp)
{
	struct vir_region *vr;
	struct phys_region *pr;
	vir_bytes used = 0, weighted = 0;
	region_iter v_iter;
	region_start_iter_least(&vmp->vm_regions_avl, &v_iter);

	while((vr = region_get_iter(&v_iter))) {
		vir_bytes voffset;
		region_incr_iter(&v_iter);
		if(vr->flags & VR_DIRECT)
			continue;
		for(voffset = 0; voffset < vr->length; voffset+=VM_PAGE_SIZE) {
			if(!(pr = physblock_get(vr, voffset))) continue;
			used += VM_PAGE_SIZE;
			weighted += VM_PAGE_SIZE / pr->ph->refcount;
		}
	}

	printf("%6lukB  %6lukB\n", used/1024, weighted/1024);

	return;
}

void map_setparent(struct vmproc *vmp)
{
	region_iter iter;
	struct vir_region *vr;
        region_start_iter_least(&vmp->vm_regions_avl, &iter);
        while((vr = region_get_iter(&iter))) {
                USE(vr, vr->parent = vmp;);
                region_incr_iter(&iter);
        }
}

unsigned int physregions(struct vir_region *vr)
{
	unsigned int n =  0;
	vir_bytes voffset;
	for(voffset = 0; voffset < vr->length; voffset += VM_PAGE_SIZE) {
		if(physblock_get(vr, voffset))
			n++;
	}
	return n;
}

