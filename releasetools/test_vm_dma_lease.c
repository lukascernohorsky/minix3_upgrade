/* Host fixture for the actual VM-internal lease policy. */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "dma_lease.h"

struct fake {
	uint32_t next;
	unsigned calls, pages;
	int fail, fixed;
};
static int allocate(void *ctx, unsigned pages, uint32_t *base)
{
	struct fake *f = ctx;
	f->calls++;
	if (f->fail)
		return -1;
	f->pages += pages;
	*base = f->next;
	if (!f->fixed)
		f->next += pages * DMA_LEASE_PAGE;
	return 0;
}

int main(void)
{
	struct dma_lease_table t = {0};
	struct dma_lease a, b;
	struct fake f = {0x100000, 0, 0, 0, 0};
	unsigned i;
	const int32_t old_owner = 0x1000a, new_owner = 0x2000a;
	assert(DMA_LEASE_MAX_BYTES == 1024U*1024U);
	assert(!dma_lease_has_any(&t));
	assert(dma_lease_acquire(&t, 0, 2, 4096, allocate,&f,&a)==DMA_LEASE_INVALID);
	assert(dma_lease_acquire(&t, -1, 2, 4096, allocate,&f,&a)==DMA_LEASE_INVALID);
	assert(dma_lease_acquire(&t, old_owner, 0x10000, 4096, allocate,&f,&a)==DMA_LEASE_INVALID);
	assert(dma_lease_acquire(&t, old_owner, 2, 0, allocate,&f,&a)==DMA_LEASE_INVALID);
	assert(dma_lease_acquire(&t, old_owner, 2, 4095, allocate,&f,&a)==DMA_LEASE_INVALID);
	assert(dma_lease_acquire(&t, old_owner, 2, 65537, allocate,&f,&a)==DMA_LEASE_INVALID);
	assert(!f.calls);
	f.fail = 1;
	memset(&a, 0x55, sizeof(a));
	assert(dma_lease_acquire(&t, old_owner, 2, 4096, allocate,&f,&a)==DMA_LEASE_NOMEM);
	assert(!dma_lease_has_any(&t) && a.token==0x55555555);
	f.fail = 0;
	assert(dma_lease_acquire(&t, old_owner, 2, 4096, allocate,&f,&a)==DMA_LEASE_OK);
	assert(a.owner==old_owner && a.bdf==2 && a.token==1 && a.physical==0x100000);
	assert(a.bytes==4096 && a.state==DMA_LEASE_ACTIVE);
	assert(dma_lease_has_owner(&t, old_owner) && !dma_lease_has_owner(&t,new_owner));
	assert(dma_lease_acquire(&t,new_owner,2,4096,allocate,&f,&b)==DMA_LEASE_BUSY);
	assert(dma_lease_quarantine(&t,new_owner,2,a.token)==DMA_LEASE_STALE);
	assert(dma_lease_quarantine(&t,old_owner,3,a.token)==DMA_LEASE_STALE);
	assert(dma_lease_quarantine(&t,old_owner,2,0)==DMA_LEASE_INVALID);
	assert(dma_lease_quarantine(&t,old_owner,2,DMA_LEASE_MAX+1)==DMA_LEASE_INVALID);
	assert(dma_lease_owner_lost(&t,new_owner)==0);
	assert(dma_lease_owner_lost(&t,old_owner)==1);
	assert(dma_lease_owner_lost(&t,old_owner)==0);
	assert(dma_lease_quarantine(&t,old_owner,2,a.token)==DMA_LEASE_ALREADY);
	assert(dma_lease_acquire(&t,new_owner,2,4096,allocate,&f,&b)==DMA_LEASE_BUSY);
	assert(dma_lease_acquire(&t,new_owner,3,4096,allocate,&f,&b)==DMA_LEASE_OK);
	assert(b.token!=a.token && b.physical>=a.physical+a.bytes);
	assert(dma_lease_quarantine(&t,new_owner,3,b.token)==DMA_LEASE_OK);
	assert(dma_lease_quarantine(&t,new_owner,3,b.token)==DMA_LEASE_ALREADY);

	memset(&t,0,sizeof(t)); f.next=0x100000; f.pages=0;
	for(i=0;i<DMA_LEASE_MAX;i++) {
		assert(dma_lease_acquire(&t,old_owner,i,65536,allocate,&f,&a)==DMA_LEASE_OK);
		assert(a.token==i+1);
		assert(dma_lease_quarantine(&t,old_owner,i,a.token)==DMA_LEASE_OK);
	}
	assert(f.pages*DMA_LEASE_PAGE==DMA_LEASE_MAX_BYTES);
	assert(dma_lease_acquire(&t,old_owner,DMA_LEASE_MAX,4096,allocate,&f,&a)==DMA_LEASE_NOSPACE);
	assert(dma_lease_has_any(&t));

	memset(&t,0,sizeof(t)); f.fixed=1; f.next=0xfffff000U;
	assert(dma_lease_acquire(&t,old_owner,1,4096,allocate,&f,&a)==DMA_LEASE_OK);
	assert(dma_lease_acquire(&t,new_owner,2,4096,allocate,&f,&b)==DMA_LEASE_CORRUPT);
	assert(t.poisoned && t.slots[1].state==DMA_LEASE_QUARANTINED);
	assert(dma_lease_acquire(&t,new_owner,3,4096,allocate,&f,&b)==DMA_LEASE_CORRUPT);

	memset(&t,0,sizeof(t)); f.next=0xfffff000U;
	assert(dma_lease_acquire(&t,old_owner,1,8192,allocate,&f,&a)==DMA_LEASE_CORRUPT);
	assert(t.poisoned && dma_lease_has_any(&t));
	memset(&t,0,sizeof(t)); f.next=0x100001;
	assert(dma_lease_acquire(&t,old_owner,1,4096,allocate,&f,&a)==DMA_LEASE_CORRUPT);
	memset(&t,0,sizeof(t)); f.next=0;
	assert(dma_lease_acquire(&t,old_owner,1,4096,allocate,&f,&a)==DMA_LEASE_CORRUPT);
	puts("VM DMA lease capacity, endpoint generations, quarantine and fail-closed spans passed");
	return 0;
}
