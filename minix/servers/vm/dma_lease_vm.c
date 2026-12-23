/*
 * Internal VM allocator for experimental DMA leases.
 * No VM call, driver permission or driver mapping is introduced here.
 * A future authenticated PCI-mediated request must bind the BDF and owner
 * before obtaining a lease. An ordinary process cannot invoke this.
 */
#define _SYSTEM 1
#include <minix/drivers.h>
#include "glo.h"
#include "proto.h"
#include "dma_lease.h"

/* Kept exclusively in VM; no pointer escapes to a driver. The physical
 * allocator clears its free bitmap independently of process mappings. */
static struct dma_lease_table leases;

static int
reserve_pages(void *UNUSED(ctx), unsigned pages, uint32_t *physical)
{
	phys_clicks clicks;

	/* The 32-bit physical address and fixed page geometry are intentional
	 * for the x86 USB2 and other legacy DMA targets. */
	if (CLICK_SIZE != DMA_LEASE_PAGE || VM_PAGE_SIZE != DMA_LEASE_PAGE)
		return -1;
	clicks = alloc_mem(pages, PAF_CLEAR | PAF_CONTIG);
	if (clicks == NO_MEM)
		return -1;
	/* An unexpected allocator result must be quarantined, never freed. */
	if ((uint64_t)clicks * DMA_LEASE_PAGE > UINT32_MAX)
		*physical = 0;
	else
		*physical = (uint32_t)clicks * DMA_LEASE_PAGE;
	return 0;
}

enum dma_lease_rc
vm_dma_lease_acquire(endpoint_t owner, uint32_t bdf, uint32_t bytes,
	struct dma_lease *result)
{
	int n;
	/* Only an authenticated internal caller may use this allocator.
	 * Validate full endpoint generation, a live VM slot and no pending
	 * exit, not the slot number alone. Never allocate in parallel VM/LU. */
	if (owner == VM_PROC_NR || vm_isokendpt(owner, &n) != OK ||
	    (vmproc[n].vm_flags & VMF_EXITING))
		return DMA_LEASE_INVALID;
	if (num_vm_instances != 1)
		return DMA_LEASE_BUSY;
	return dma_lease_acquire(&leases, owner, bdf, bytes,
	    reserve_pages, NULL, result);
}

enum dma_lease_rc
vm_dma_lease_quarantine(endpoint_t owner, uint32_t bdf, uint32_t token)
{
	int n;
	if (vm_isokendpt(owner, &n) != OK)
		return DMA_LEASE_STALE;
	return dma_lease_quarantine(&leases, owner, bdf, token);
}

void
vm_dma_owner_lost(endpoint_t owner)
{
	(void)dma_lease_owner_lost(&leases, owner);
}

int
vm_dma_has_owner(endpoint_t owner)
{
	return dma_lease_has_owner(&leases, owner);
}

int
vm_dma_has_any(void)
{
	return dma_lease_has_any(&leases);
}
