/* This file is concerned with allocating and freeing arbitrary-size blocks of
 * physical memory.
 */

#define _SYSTEM 1

#include <minix/com.h>
#include <minix/callnr.h>
#include <minix/type.h>
#include <minix/config.h>
#include <minix/const.h>
#include <minix/sysutil.h>
#include <minix/syslib.h>
#include <minix/debug.h>
#include <minix/bitmap.h>

#include <sys/mman.h>

#include <limits.h>
#include <string.h>
#include <errno.h>
#include <assert.h>
#include <memory.h>

#include "vm.h"
#include "proto.h"
#include "util.h"
#include "glo.h"
#include "sanitycheck.h"
#include "memlist.h"

/* Number of physical pages in a 32-bit address space */
#define NUMBER_PHYSICAL_PAGES (int)(0x100000000ULL/VM_PAGE_SIZE)
#define PAGE_BITMAP_CHUNKS BITMAP_CHUNKS(NUMBER_PHYSICAL_PAGES)
static bitchunk_t free_pages_bitmap[PAGE_BITMAP_CHUNKS];
/* All RAM ever admitted to the allocator, including allocated pages. */
static bitchunk_t known_ram_bitmap[PAGE_BITMAP_CHUNKS];
/* Device aperture/balloon pages cannot have ordinary direct mappings.
 * Held pages must not be allocated or returned by a process teardown.
 * Frozen online memory may still have live consumers: their later frees
 * are retained, never made available to another allocation. */
static bitchunk_t device_pages_bitmap[PAGE_BITMAP_CHUNKS];
static bitchunk_t hotplug_pages_bitmap[PAGE_BITMAP_CHUNKS];
static bitchunk_t held_pages_bitmap[PAGE_BITMAP_CHUNKS];
static bitchunk_t frozen_pages_bitmap[PAGE_BITMAP_CHUNKS];
static unsigned device_pages;
#define PAGE_CACHE_MAX 10000
static int free_page_cache[PAGE_CACHE_MAX];
static int free_page_cache_size = 0;

/* Used for sanity check. */
static phys_bytes mem_low, mem_high;

static void free_pages(phys_bytes addr, int pages);
static phys_clicks alloc_pages(int pages, int flags);

#if SANITYCHECKS
struct {
	int used;
	const char *file;
	int line;
} pagemap[NUMBER_PHYSICAL_PAGES];
#endif

#define page_isfree(i) GET_BIT(free_pages_bitmap, i)

#define RESERVEDMAGIC		0x6e4c74d5
#define MAXRESERVEDPAGES	300
#define MAXRESERVEDQUEUES	 15

static struct reserved_pages {
	struct reserved_pages *next;	/* next in use */
	int max_available;	/* queue depth use, 0 if not in use at all */
	int npages;		/* number of consecutive pages */
	int mappedin;		/* must reserved pages also be mapped? */
	int n_available;	/* number of queue entries */
	int allocflags;		/* allocflags for alloc_mem */
	struct reserved_pageslot {
		phys_bytes	phys;
		void		*vir;
	} slots[MAXRESERVEDPAGES];
	u32_t magic;
} reservedqueues[MAXRESERVEDQUEUES], *first_reserved_inuse = NULL;

int missing_spares = 0;

static void sanitycheck_queues(void)
{
	struct reserved_pages *mrq;
	int m = 0;

	for(mrq = first_reserved_inuse; mrq; mrq = mrq->next) {
		assert(mrq->max_available > 0);
		assert(mrq->max_available >= mrq->n_available);
		m += mrq->max_available - mrq->n_available;
	}

	assert(m == missing_spares);
}

static void sanitycheck_rq(struct reserved_pages *rq)
{
	assert(rq->magic == RESERVEDMAGIC);
	assert(rq->n_available >= 0);
	assert(rq->n_available <= MAXRESERVEDPAGES);
	assert(rq->n_available <= rq->max_available);

	sanitycheck_queues();
}

void *reservedqueue_new(int max_available, int npages, int mapped, int allocflags)
{
	int r;
	struct reserved_pages *rq;

	assert(max_available > 0);
	assert(max_available < MAXRESERVEDPAGES);
	assert(npages > 0);
	assert(npages < 10);

	for(r = 0; r < MAXRESERVEDQUEUES; r++)
		if(!reservedqueues[r].max_available)
			break;

	if(r >= MAXRESERVEDQUEUES) {
		printf("VM: %d reserved queues in use\n", MAXRESERVEDQUEUES);
		return NULL;
	}

	rq = &reservedqueues[r];

	memset(rq, 0, sizeof(*rq));
	rq->next = first_reserved_inuse;
	first_reserved_inuse = rq;

	rq->max_available = max_available;
	rq->npages = npages;
	rq->mappedin = mapped;
	rq->allocflags = allocflags;
	rq->magic = RESERVEDMAGIC;

	missing_spares += max_available;

	return rq;
}

static void
reservedqueue_fillslot(struct reserved_pages *rq,
	struct reserved_pageslot *rps, phys_bytes ph, void *vir)
{
	rps->phys = ph;
	rps->vir = vir;
	assert(missing_spares > 0);
	if(rq->mappedin) assert(vir);
	missing_spares--;
	rq->n_available++;
}

static int
reservedqueue_addslot(struct reserved_pages *rq)
{
	phys_bytes cl, cl_addr;
	void *vir;
	struct reserved_pageslot *rps;

	sanitycheck_rq(rq);

	if((cl = alloc_mem(rq->npages, rq->allocflags)) == NO_MEM)
		return ENOMEM;

	cl_addr = CLICK2ABS(cl);

	vir = NULL;

	if(rq->mappedin) {
		if(!(vir = vm_mappages(cl_addr, rq->npages))) {
			free_mem(cl, rq->npages);
			printf("reservedqueue_addslot: vm_mappages failed\n");
			return ENOMEM;
		}
	}

	rps = &rq->slots[rq->n_available];

	reservedqueue_fillslot(rq, rps, cl_addr, vir);

	return OK;
}

void reservedqueue_add(void *rq_v, void *vir, phys_bytes ph)
{
	struct reserved_pages *rq = rq_v;
	struct reserved_pageslot *rps;

	sanitycheck_rq(rq);

	rps = &rq->slots[rq->n_available];

	reservedqueue_fillslot(rq, rps, ph, vir);
}

static int reservedqueue_fill(void *rq_v)
{
	struct reserved_pages *rq = rq_v;
	int r;

	sanitycheck_rq(rq);

	while(rq->n_available < rq->max_available)
		if((r=reservedqueue_addslot(rq)) != OK)
			return r;

	return OK;
}

int
reservedqueue_alloc(void *rq_v, phys_bytes *ph, void **vir)
{
	struct reserved_pages *rq = rq_v;
	struct reserved_pageslot *rps;

	sanitycheck_rq(rq);

	if(rq->n_available < 1) return ENOMEM;

	rq->n_available--;
	missing_spares++;
	rps = &rq->slots[rq->n_available];

	*ph = rps->phys;
	*vir = rps->vir;

	sanitycheck_rq(rq);

	return OK;
}

void alloc_cycle(void)
{
	struct reserved_pages *rq;
	sanitycheck_queues();
	for(rq = first_reserved_inuse; rq && missing_spares > 0; rq = rq->next) {
		sanitycheck_rq(rq);
		reservedqueue_fill(rq);
		sanitycheck_rq(rq);
	}
	sanitycheck_queues();
}

/*===========================================================================*
 *				alloc_mem				     *
 *===========================================================================*/
#if defined(__x86_64__)
/* Early self allocation must not recurse into the cache or VM pager. */
phys_clicks alloc_vm_self(int pages)
{
  if (pages<1 || pages>1024) return NO_MEM;
  return alloc_pages(pages,0);
}
#endif

phys_clicks alloc_mem(phys_clicks clicks, u32_t memflags)
{
/* Allocate a block of memory from the free list using first fit. The block
 * consists of a sequence of contiguous bytes, whose length in clicks is
 * given by 'clicks'.  A pointer to the block is returned.  The block is
 * always on a click boundary.  This procedure is called when memory is
 * needed for FORK or EXEC.
 */
  phys_clicks mem = NO_MEM, align_clicks = 0;

  if(memflags & PAF_ALIGN64K) {
  	align_clicks = (64 * 1024) / CLICK_SIZE;
	clicks += align_clicks;
  } else if(memflags & PAF_ALIGN16K) {
	align_clicks = (16 * 1024) / CLICK_SIZE;
	clicks += align_clicks;
  }

  do {
	mem = alloc_pages(clicks, memflags);
  } while(mem == NO_MEM && cache_freepages(clicks) > 0);

  if(mem == NO_MEM)
  	return mem;

  if(align_clicks) {
  	phys_clicks o;
  	o = mem % align_clicks;
  	if(o > 0) {
  		phys_clicks e;
  		e = align_clicks - o;
	  	free_mem(mem, e);
	  	mem += e;
	}
  }

  return mem;
}

void mem_add_total_pages(int pages)
{
	total_pages += pages;
}

/*===========================================================================*
 *				free_mem				     *
 *===========================================================================*/
void free_mem(phys_clicks base, phys_clicks clicks)
{
/* Return a block of free memory to the hole list.  The parameters tell where
 * the block starts in physical memory and how big it is.  The block is added
 * to the hole list.  If it is contiguous with an existing hole on either end,
 * it is merged with the hole or holes.
 */
  if (clicks == 0) return;

  assert(CLICK_SIZE == VM_PAGE_SIZE);
  if (base >= NUMBER_PHYSICAL_PAGES ||
      clicks > NUMBER_PHYSICAL_PAGES - base)
      panic("free_mem: invalid physical range");
  /* Validate the entire range before changing the allocator. */
  for (phys_clicks i = base; i < base + clicks; i++) {
      if (GET_BIT(held_pages_bitmap, i) &&
          !GET_BIT(frozen_pages_bitmap, i))
          panic("free_mem: device-owned physical page");
  }
  free_pages(base, clicks);
  return;
}

/*===========================================================================*
 *				mem_init				     *
 *===========================================================================*/
void mem_init(struct memory *chunks)
{
/* Initialize hole lists.  There are two lists: 'hole_head' points to a linked
 * list of all the holes (unused memory) in the system; 'free_slots' points to
 * a linked list of table entries that are not in use.  Initially, the former
 * list has one entry for each chunk of physical memory, and the second
 * list links together the remaining table slots.  As memory becomes more
 * fragmented in the course of time (i.e., the initial big holes break up into
 * smaller holes), new table slots are needed to represent them.  These slots
 * are taken from the list headed by 'free_slots'.
 */
  int i, first = 0;

  total_pages = 0;

  memset(free_pages_bitmap, 0, sizeof(free_pages_bitmap));
  memset(known_ram_bitmap, 0, sizeof(known_ram_bitmap));
  memset(device_pages_bitmap, 0, sizeof(device_pages_bitmap));
  memset(hotplug_pages_bitmap, 0, sizeof(hotplug_pages_bitmap));
  memset(held_pages_bitmap, 0, sizeof(held_pages_bitmap));
  memset(frozen_pages_bitmap, 0, sizeof(frozen_pages_bitmap));
  free_page_cache_size = 0;
  device_pages = 0;

  /* Use the chunks of physical memory to allocate holes. */
  for (i=NR_MEMS-1; i>=0; i--) {
  	if (chunks[i].size > 0) {
		phys_bytes from = CLICK2ABS(chunks[i].base),
			to = CLICK2ABS(chunks[i].base+chunks[i].size)-1;
		if(first || from < mem_low) mem_low = from;
		if(first || to > mem_high) mem_high = to;
		free_mem(chunks[i].base, chunks[i].size);
		total_pages += chunks[i].size;
		first = 0;
	}
  }
}

#if SANITYCHECKS
void mem_sanitycheck(const char *file, int line)
{
	int i;
	for(i = 0; i < NUMBER_PHYSICAL_PAGES; i++) {
		if(!page_isfree(i)) continue;
		MYASSERT(usedpages_add(i * VM_PAGE_SIZE, VM_PAGE_SIZE) == OK);
	}
}
#endif

void memstats(int *nodes, int *pages, int *largest)
{
	int i;
	*nodes = 0;
	*pages = 0;
	*largest = 0;

	for(i = 0; i < NUMBER_PHYSICAL_PAGES; i++) {
		int size = 0;
		while(i < NUMBER_PHYSICAL_PAGES && page_isfree(i)) {
			size++;
			i++;
		}
		if(size == 0) continue;
		(*nodes)++;
		(*pages)+= size;
		if(size > *largest)
			*largest = size;
	}
}

/* NO_MEM has phys_clicks width; returning signed int sign-extends the
 * sentinel on LP64, skipping the fallback scan and losing free runs. */
static phys_clicks findbit(int low, int startscan, int pages, int memflags, int *len)
{
	int run_length = 0, i;
	int freerange_start = startscan;

	for(i = startscan; i >= low; i--) {
		if(!page_isfree(i)) {
			int pi;
			int chunk = i/BITCHUNK_BITS, moved = 0;
			run_length = 0;
			pi = i;
			while(chunk > 0 &&
			   !MAP_CHUNK(free_pages_bitmap, chunk*BITCHUNK_BITS)) {
				chunk--;
				moved = 1;
			}
			if(moved) { i = chunk * BITCHUNK_BITS + BITCHUNK_BITS; }
			continue;
		}
		if(!run_length) { freerange_start = i; run_length = 1; }
		else { freerange_start--; run_length++; }
		assert(run_length <= pages);
		if(run_length == pages) {
			/* good block found! */
			*len = run_length;
			return freerange_start;
		}
	}

	return NO_MEM;
}

/*===========================================================================*
 *				alloc_pages				     *
 *===========================================================================*/
static phys_clicks alloc_pages(int pages, int memflags)
{
	phys_bytes boundary16 = 16 * 1024 * 1024 / VM_PAGE_SIZE;
	phys_bytes boundary1  =  1 * 1024 * 1024 / VM_PAGE_SIZE;
	phys_clicks mem = NO_MEM, i;	/* page number */
	int maxpage = NUMBER_PHYSICAL_PAGES - 1;
	static int lastscan = -1;
	int startscan, run_length;

	if(memflags & PAF_LOWER16MB)
		maxpage = boundary16 - 1;
	else if(memflags & PAF_LOWER1MB)
		maxpage = boundary1 - 1;
	else {
		/* no position restrictions: check page cache */
		if(pages == 1) {
			while(free_page_cache_size > 0) {
				i = free_page_cache[free_page_cache_size-1];
				if(page_isfree(i)) {
					free_page_cache_size--;
					mem = i;
					assert(mem != NO_MEM);
					run_length = 1;
					break;
				}
				free_page_cache_size--;
			}
		}
	}

	if(lastscan < maxpage && lastscan >= 0)
		startscan = lastscan;
	else	startscan = maxpage;

	if(mem == NO_MEM)
		mem = findbit(0, startscan, pages, memflags, &run_length);
	if(mem == NO_MEM)
		mem = findbit(0, maxpage, pages, memflags, &run_length);
	if(mem == NO_MEM)
		return NO_MEM;

	/* remember for next time */
	lastscan = mem;

	for(i = mem; i < mem + pages; i++) {
		UNSET_BIT(free_pages_bitmap, i);
	}

	if(memflags & PAF_CLEAR) {
		int s;
		if ((s= sys_memset(NONE, 0, CLICK_SIZE*mem,
			VM_PAGE_SIZE*pages)) != OK) 
			panic("alloc_mem: sys_memset failed: %d", s);
	}

	return mem;
}

/*===========================================================================*
 *				free_pages				     *
 *===========================================================================*/
static void free_pages(phys_bytes pageno, int npages)
{
	int i, lim = pageno + npages - 1;

	for(i = pageno; i <= lim; i++) {
		if (GET_BIT(frozen_pages_bitmap, i))
			continue;
#if JUNKFREE
		if (sys_memset(NONE, 0xa5a5a5a5,
		    (phys_bytes)i * VM_PAGE_SIZE, VM_PAGE_SIZE) != OK)
			panic("free_pages: sys_memset failed");
#endif
		SET_BIT(known_ram_bitmap, i);
		SET_BIT(free_pages_bitmap, i);
		if(free_page_cache_size < PAGE_CACHE_MAX) {
			free_page_cache[free_page_cache_size++] = i;
		}
	}
}

/*
 * Device ownership backend. Called only by the VM-private registry.
 * All checks precede bitmap mutations; VM serializes these operations
 * with its normal allocations, frees and mappings. No allocation uses
 * a second free list and stale page-cache entries still check page_isfree.
 */
static int
device_range_valid(uint64_t base, uint64_t bytes, unsigned *first,
    unsigned *count)
{
	if (!base || !bytes || base % VM_PAGE_SIZE || bytes % VM_PAGE_SIZE ||
	    base >= UINT64_C(0x100000000) ||
	    bytes > UINT64_C(0x100000000) - base ||
	    bytes > VM_PAGE_OWNER_EXTERNAL_MAX)
		return EINVAL;
	*first = (unsigned)(base / VM_PAGE_SIZE);
	*count = (unsigned)(bytes / VM_PAGE_SIZE);
	return OK;
}

int
vm_phys_device_overlap(uint64_t base, uint64_t bytes)
{
	uint64_t last, first;
	if (!device_pages || !bytes || base >= UINT64_C(0x100000000))
		return 0;
	if (bytes > UINT64_C(0x100000000) - base)
		bytes = UINT64_C(0x100000000) - base;
	first = base / VM_PAGE_SIZE;
	last = (base + bytes - 1) / VM_PAGE_SIZE;
	for (; first <= last; first++)
		if (GET_BIT(device_pages_bitmap, (unsigned)first))
			return 1;
	return 0;
}

int
vm_phys_balloon_hold(phys_clicks first, unsigned count)
{
	if (!first || first >= NUMBER_PHYSICAL_PAGES || !count ||
	    count > NUMBER_PHYSICAL_PAGES - first)
		return EINVAL;
	for (unsigned i = first; i < first + count; i++)
		if (!GET_BIT(known_ram_bitmap, i) || page_isfree(i) ||
		    GET_BIT(device_pages_bitmap, i))
			return EBUSY;
	for (unsigned i = first; i < first + count; i++) {
		SET_BIT(device_pages_bitmap, i);
		SET_BIT(held_pages_bitmap, i);
	}
	device_pages += count;
	return OK;
}

int
vm_phys_balloon_release(uint64_t base, uint64_t bytes)
{
	unsigned first, count;
	int r = device_range_valid(base, bytes, &first, &count);
	if (r != OK) return r;
	for (unsigned i = first; i < first + count; i++)
		if (!GET_BIT(known_ram_bitmap, i) || page_isfree(i) ||
		    !GET_BIT(device_pages_bitmap, i) ||
		    GET_BIT(hotplug_pages_bitmap, i) ||
		    !GET_BIT(held_pages_bitmap, i) ||
		    GET_BIT(frozen_pages_bitmap, i))
			return EBUSY;
	/* Clear before making pages allocatable. If clearing fails,
	 * leave every page held and do not recycle the record. */
	r = sys_memset(NONE, 0, (phys_bytes)base, (phys_bytes)bytes);
	if (r != OK) return r;
	for (unsigned i = first; i < first + count; i++) {
		UNSET_BIT(device_pages_bitmap, i);
		UNSET_BIT(held_pages_bitmap, i);
	}
	device_pages -= count;
	free_mem(first, count);
	return OK;
}

int
vm_phys_external_hold(uint64_t base, uint64_t bytes, int hotplug)
{
	unsigned first, count;
	int r = device_range_valid(base, bytes, &first, &count);
	if (r != OK) return r;
	/* This negative check is NOT platform authorization. The caller
	 * must already have a trusted positive aperture reservation. */
	for (unsigned i = first; i < first + count; i++)
		if (GET_BIT(known_ram_bitmap, i) || page_isfree(i) ||
		    GET_BIT(device_pages_bitmap, i))
			return EBUSY;
	for (unsigned i = first; i < first + count; i++) {
		SET_BIT(device_pages_bitmap, i);
		SET_BIT(held_pages_bitmap, i);
		if (hotplug) SET_BIT(hotplug_pages_bitmap, i);
	}
	device_pages += count;
	return OK;
}

int
vm_phys_external_online(uint64_t base, uint64_t bytes)
{
	unsigned first, count;
	int r = device_range_valid(base, bytes, &first, &count);
	if (r != OK) return r;
	if (total_pages < 0 || count > (unsigned)(INT_MAX - total_pages))
		return EOVERFLOW;
	for (unsigned i = first; i < first + count; i++)
		if (!GET_BIT(hotplug_pages_bitmap, i) ||
		    !GET_BIT(device_pages_bitmap, i) || page_isfree(i) ||
		    !GET_BIT(held_pages_bitmap, i) ||
		    GET_BIT(frozen_pages_bitmap, i))
			return EBUSY;
	/* Only after a verified PLUG ACK (or confirmed UNPLUG NACK).
	 * Do not give the contents of new host pages to users. */
	r = sys_memset(NONE, 0, (phys_bytes)base, (phys_bytes)bytes);
	if (r != OK) return r;
	for (unsigned i = first; i < first + count; i++)
		UNSET_BIT(held_pages_bitmap, i);
	free_mem(first, count);
	total_pages += (int)count;
	return OK;
}

int
vm_phys_external_offline(uint64_t base, uint64_t bytes, int freeze)
{
	unsigned first, count;
	int r = device_range_valid(base, bytes, &first, &count);
	if (r != OK) return r;
	if (total_pages < 0 || count > (unsigned)total_pages)
		return EINVAL;
	for (unsigned i = first; i < first + count; i++)
		if (!GET_BIT(hotplug_pages_bitmap, i) ||
		    !GET_BIT(device_pages_bitmap, i) ||
		    !GET_BIT(known_ram_bitmap, i) ||
		    GET_BIT(held_pages_bitmap, i) ||
		    (!freeze && !page_isfree(i)))
			return EBUSY;
	for (unsigned i = first; i < first + count; i++) {
		UNSET_BIT(free_pages_bitmap, i);
		SET_BIT(held_pages_bitmap, i);
		if (freeze) SET_BIT(frozen_pages_bitmap, i);
	}
	total_pages -= (int)count;
	return OK;
}

/*===========================================================================*
 *				printmemstats				     *
 *===========================================================================*/
void printmemstats(void)
{
	int nodes, pages, largest;
        memstats(&nodes, &pages, &largest);
        printf("%d blocks, %d pages (%lukB) free, largest %d pages (%lukB)\n",
                nodes, pages, (unsigned long) pages * (VM_PAGE_SIZE/1024),
		largest, (unsigned long) largest * (VM_PAGE_SIZE/1024));
}


#if SANITYCHECKS

/*===========================================================================*
 *				usedpages_reset				     *
 *===========================================================================*/
void usedpages_reset(void)
{
	memset(pagemap, 0, sizeof(pagemap));
}

/*===========================================================================*
 *				usedpages_add				     *
 *===========================================================================*/
int usedpages_add_f(phys_bytes addr, phys_bytes len, const char *file, int line)
{
	u32_t pagestart, pages;

	if(!incheck)
		return OK;

	assert(!(addr % VM_PAGE_SIZE));
	assert(!(len % VM_PAGE_SIZE));
	assert(len > 0);

	pagestart = addr / VM_PAGE_SIZE;
	pages = len / VM_PAGE_SIZE;

	while(pages > 0) {
		phys_bytes thisaddr;
		assert(pagestart > 0);
		assert(pagestart < NUMBER_PHYSICAL_PAGES);
		thisaddr = pagestart * VM_PAGE_SIZE;
		assert(pagestart < NUMBER_PHYSICAL_PAGES);
		if(pagemap[pagestart].used) {
			static int warnings = 0;
			if(warnings++ < 100)
				printf("%s:%d: usedpages_add: addr 0x%lx reused, first %s:%d\n",
					file, line, thisaddr, pagemap[pagestart].file, pagemap[pagestart].line);
			util_stacktrace();
			return EFAULT;
		}
		pagemap[pagestart].used = 1;
		pagemap[pagestart].file = file;
		pagemap[pagestart].line = line;
		pages--;
		pagestart++;
	}

	return OK;
}

#endif
