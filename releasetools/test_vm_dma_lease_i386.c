/*
 * Freestanding i386 fixture for the actual VM allocator wrapper. It links
 * the production dma_lease*.c with a fake VM physical allocator and live
 * endpoint table, not a Linux libc or a VM guest. Run only on Linux x86.
 */
#define _SYSTEM 1
#include <minix/drivers.h>
#include "glo.h"
#include "proto.h"

struct vmproc vmproc[VMP_NR];
int num_vm_instances = 1;
static unsigned allocs, pages;
static int fail, bad;
static phys_clicks next = 0x100;
static void finish(unsigned status) __attribute__((noreturn));
static void finish(unsigned status)
{
	__asm__ volatile ("int $0x80" : : "a"(1), "b"(status) : "memory");
	for (;;) {}
}
#define CHECK(c) do { if (!(c)) finish(__LINE__); } while (0)

int vm_isokendpt(endpoint_t ep, int *n)
{
	*n = _ENDPOINT_P(ep);
	if (*n < 0 || *n >= NR_PROCS ||
	    vmproc[*n].vm_endpoint != ep ||
	    !(vmproc[*n].vm_flags & VMF_INUSE))
		return EINVAL;
	return OK;
}

phys_clicks alloc_mem(phys_clicks count, u32_t flags)
{
	phys_clicks result = next;
	CHECK(flags == (PAF_CLEAR | PAF_CONTIG));
	allocs++;
	if (fail)
		return NO_MEM;
	pages += count;
	if (bad)
		return 0;
	next += count;
	return result;
}

void _start(void)
{
	struct dma_lease a,b;
	endpoint_t owner = _ENDPOINT(1, 50), newer = _ENDPOINT(2, 50);
	vmproc[50].vm_flags = VMF_INUSE;
	vmproc[50].vm_endpoint = owner;
	CHECK(vm_dma_lease_acquire(newer, 0x18, 4096, &a)==DMA_LEASE_INVALID);
	CHECK(!allocs);
	vmproc[50].vm_flags |= VMF_EXITING;
	CHECK(vm_dma_lease_acquire(owner, 0x18, 4096, &a)==DMA_LEASE_INVALID);
	vmproc[50].vm_flags &= ~VMF_EXITING;
	num_vm_instances = 2;
	CHECK(vm_dma_lease_acquire(owner, 0x18, 4096, &a)==DMA_LEASE_BUSY);
	num_vm_instances = 1;
	CHECK(!allocs && !vm_dma_has_any());
	fail=1;
	CHECK(vm_dma_lease_acquire(owner, 0x18, 4096, &a)==DMA_LEASE_NOMEM);
	CHECK(!vm_dma_has_any());
	fail=0;
	CHECK(vm_dma_lease_acquire(owner, 0x18, 8192, &a)==DMA_LEASE_OK);
	CHECK(a.physical==0x100000 && a.owner==owner && pages==2);
	CHECK(vm_dma_has_any() && vm_dma_has_owner(owner));
	vm_dma_owner_lost(owner);
	vmproc[50].vm_endpoint = newer;
	CHECK(vm_dma_lease_quarantine(owner, 0x18, a.token)==DMA_LEASE_STALE);
	CHECK(vm_dma_lease_quarantine(newer, 0x18, a.token)==DMA_LEASE_STALE);
	CHECK(!vm_dma_has_owner(newer));
	CHECK(vm_dma_lease_acquire(newer, 0x18, 4096, &b)==DMA_LEASE_BUSY);
	CHECK(vm_dma_lease_acquire(newer, 0x19, 4096, &b)==DMA_LEASE_OK);
	CHECK(b.physical==0x102000 && b.token!=a.token && pages==3);
	CHECK(vm_dma_lease_quarantine(newer, 0x19, b.token)==DMA_LEASE_OK);
	CHECK(vm_dma_lease_quarantine(newer, 0x19, b.token)==DMA_LEASE_ALREADY);
	bad=1;
	CHECK(vm_dma_lease_acquire(newer, 0x20, 4096, &b)==DMA_LEASE_CORRUPT);
	CHECK(vm_dma_lease_acquire(newer, 0x21, 4096, &b)==DMA_LEASE_CORRUPT);
	finish(0);
}
