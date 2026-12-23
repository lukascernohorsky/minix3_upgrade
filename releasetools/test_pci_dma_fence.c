#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "dma_fence.h"

struct fake {
	struct pci_dma_binding binding;
	uint32_t id, class_rev;
	uint16_t command;
	unsigned snapshots, reads, writes;
	unsigned lose_at, resume_at, change_bdf_at, command_change_at;
	int fail_binding, fail_read, fail_write, ignore_write, alter_bits;
};

static int binding_cb(void *ctx, struct pci_dma_binding *binding)
{
	struct fake *f=ctx;
	f->snapshots++;
	if (f->fail_binding)
		return -1;
	*binding=f->binding;
	if (f->snapshots==f->lose_at) binding->owner_live=0;
	if (f->snapshots==f->resume_at) binding->owner_stopped=0;
	if (f->snapshots==f->change_bdf_at) binding->id.bdf++;
	return 0;
}
static int read32(void *ctx, unsigned off, uint32_t *v)
{
	struct fake *f=ctx;
	assert(off==0 || off==8);
	if (f->fail_read) return -1;
	*v=off==0 ? f->id : f->class_rev;
	return 0;
}
static int read16(void *ctx,unsigned off,uint16_t *v)
{
	struct fake *f=ctx;
	assert(off==4);
	f->reads++;
	if (f->reads==f->command_change_at) f->command ^= 2;
	if (f->fail_read) return -1;
	*v=f->command;
	return 0;
}
static int write16(void *ctx,unsigned off,uint16_t v)
{
	struct fake *f=ctx;
	assert(off==4 && !(v&4) && v==(f->command&~4U));
	f->writes++;
	if (f->fail_write) return -1;
	if (!f->ignore_write) f->command=v;
	if (f->alter_bits) f->command^=2;
	return 0;
}
static struct pci_dma_backend init(struct fake *f)
{
	memset(f,0,sizeof(*f));
	f->binding.id=(struct pci_dma_identity){0x1000a,0xe8,0x8086,0x27cc,0x0c0320};
	f->binding.reserved=1;
	f->binding.exact_acl=1;
	f->binding.owner_live=1;
	f->binding.owner_stopped=1;
	f->id=0x27cc8086;
	f->class_rev=0x0c032000;
	f->command=0x147;
	return (struct pci_dma_backend){f,binding_cb,read32,read16,write16};
}
int main(void)
{
	struct fake f;
	struct pci_dma_backend b=init(&f);
	struct pci_dma_identity capture, wrong;
	assert(pci_dma_capture(&b,0x1000a,&capture)==PCI_DMA_CAPTURED);
	assert(!f.writes && capture.bdf==0xe8 && capture.owner==0x1000a);
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_MASTER_OFF_UNPROVEN);
	assert(f.writes==1 && f.command==0x143);
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_MASTER_OFF_UNPROVEN);
	assert(f.writes==1); /* already disabled: no write */
	b=init(&f); assert(pci_dma_capture(&b,0x2000a,&wrong)==PCI_DMA_DENIED);
	assert(!f.writes);
	b=init(&f); f.binding.exact_acl=0;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_DENIED && !f.writes);
	b=init(&f); f.binding.reserved=0;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_DENIED && !f.writes);
	b=init(&f); f.binding.owner_stopped=0;
	assert(pci_dma_capture(&b,0x1000a,&wrong)==PCI_DMA_CAPTURED);
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_OWNER_RUNNING && !f.writes);
	b=init(&f); f.resume_at=2;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_OWNER_RUNNING && !f.writes);
	b=init(&f); f.lose_at=3;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_DENIED && f.writes==1);
	b=init(&f); f.change_bdf_at=2;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_IDENTITY_CHANGED && !f.writes);
	b=init(&f); wrong=capture; wrong.bdf++;
	assert(pci_dma_contain(&b,&wrong)==PCI_DMA_IDENTITY_CHANGED && !f.writes);
	b=init(&f); f.id=UINT32_MAX;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_IDENTITY_CHANGED && !f.writes);
	b=init(&f); f.class_rev=0x0c030000;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_IDENTITY_CHANGED && !f.writes);
	b=init(&f); f.binding.id.product=0x1234; f.id=0x12348086;
	assert(pci_dma_capture(&b,0x1000a,&wrong)==PCI_DMA_DENIED && !f.writes);
	b=init(&f); f.binding.id.vendor=0x1234;
	assert(pci_dma_capture(&b,0x1000a,&wrong)==PCI_DMA_DENIED && !f.writes);
	b=init(&f); f.fail_binding=1;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_IO && !f.writes);
	b=init(&f); f.fail_read=1;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_IO && !f.writes);
	b=init(&f); f.fail_write=1;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_IO && f.writes==1);
	b=init(&f); f.command_change_at=2;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_IO && !f.writes);
	b=init(&f); f.ignore_write=1;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_MASTER_STILL_ON && f.writes==1);
	b=init(&f); f.alter_bits=1;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_IO && f.writes==1);
	b=init(&f); f.command=UINT16_MAX;
	assert(pci_dma_contain(&b,&capture)==PCI_DMA_IO && !f.writes);
	puts("PCI exact identity/owner containment, readback and no reclaim proof passed");
	return 0;
}
