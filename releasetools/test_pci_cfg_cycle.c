#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include "cfg_cycle.h"

struct fake {
	unsigned selects, reads, writes;
	uint32_t expected, written, data;
	unsigned port, width;
	int fail_select, fail_data, fail_cleanup;
};
static int select_cb(void *ctx,uint32_t v)
{
	struct fake *f=ctx;
	f->selects++;
	if (v) {
		assert(v==f->expected);
		return f->fail_select ? EIO : 0;
	}
	return f->fail_cleanup ? EPERM : 0;
}
static int read_cb(void *ctx,unsigned port,unsigned width,uint32_t *v)
{
	struct fake *f=ctx;
	f->reads++;
	assert(port==f->port && width==f->width);
	*v=f->data; /* Even when error, output must not leak. */
	return f->fail_data ? EBUSY : 0;
}
static int write_cb(void *ctx,unsigned port,unsigned width,uint32_t v)
{
	struct fake *f=ctx;
	f->writes++;
	assert(port==f->port && width==f->width);
	f->written=v;
	return f->fail_data ? EBUSY : 0;
}
static struct pci_cfg_io init(struct fake *f,unsigned reg,unsigned width)
{
	memset(f,0,sizeof(*f));
	f->expected=0x80000000U|(0x12U<<16)|(0x1fU<<11)|(3U<<8)|(reg&~3U);
	f->port=0xcfc+(reg&3);
	f->width=width;
	f->data=0x89abcdef;
	return (struct pci_cfg_io){f,select_cb,read_cb,write_cb};
}
int main(void)
{
	struct fake f;
	struct pci_cfg_io io;
	uint32_t value;
	unsigned width,reg;
	for(width=1;width<=4;width*=2) {
		reg=256-width;
		io=init(&f,reg,width);
		value=0;
		assert(!pci_cfg_cycle(&io,0x12,0x1f,3,reg,width,0,&value));
		assert(value==(f.data&(width==1?0xffU:width==2?0xffffU:UINT32_MAX)));
		assert(f.selects==2 && f.reads==1 && !f.writes);
		io=init(&f,reg,width); f.data=UINT32_MAX;
		assert(!pci_cfg_cycle(&io,0x12,0x1f,3,reg,width,0,&value));
		assert(value==(width==1?0xffU:width==2?0xffffU:UINT32_MAX));
		io=init(&f,reg,width);
		assert(!pci_cfg_cycle(&io,0x12,0x1f,3,reg,width,1,&value));
		assert(f.selects==2 && !f.reads && f.writes==1 && f.written==value);
	}
	io=init(&f,4,2); f.fail_select=1; value=0x42;
	assert(pci_cfg_cycle(&io,0x12,0x1f,3,4,2,0,&value)==EIO);
	assert(value==0x42 && f.selects==2 && !f.reads && !f.writes);
	io=init(&f,4,2); f.fail_select=1;
	assert(pci_cfg_cycle(&io,0x12,0x1f,3,4,2,1,&value)==EIO);
	assert(f.selects==2 && !f.writes);
	io=init(&f,4,2); f.fail_data=1; f.fail_cleanup=1;
	assert(pci_cfg_cycle(&io,0x12,0x1f,3,4,2,0,&value)==EBUSY);
	assert(f.selects==2 && f.reads==1 && value==0x42);
	io=init(&f,4,2); f.fail_data=1;
	assert(pci_cfg_cycle(&io,0x12,0x1f,3,4,2,1,&value)==EBUSY);
	assert(f.selects==2 && f.writes==1);
	io=init(&f,4,2); f.fail_cleanup=1;
	assert(pci_cfg_cycle(&io,0x12,0x1f,3,4,2,0,&value)==EPERM);
	assert(f.selects==2 && f.reads==1 && value==0x42);
	io=init(&f,4,2); f.fail_cleanup=1;
	assert(pci_cfg_cycle(&io,0x12,0x1f,3,4,2,1,&value)==EPERM);
	assert(f.selects==2 && f.writes==1);
	io=init(&f,4,2);
	assert(pci_cfg_cycle(&io,0x12,0x1f,3,5,2,0,&value)==EINVAL);
	assert(pci_cfg_cycle(&io,0x12,0x1f,3,255,2,0,&value)==EINVAL);
	assert(pci_cfg_cycle(&io,0x12,0x1f,3,253,4,1,&value)==EINVAL);
	assert(pci_cfg_cycle(&io,256,0,0,4,2,0,&value)==EINVAL);
	assert(pci_cfg_cycle(&io,0,32,0,4,2,0,&value)==EINVAL);
	assert(pci_cfg_cycle(&io,0,0,8,4,2,0,&value)==EINVAL);
	assert(pci_cfg_cycle(&io,0,0,0,4,3,0,&value)==EINVAL);
	assert(!f.selects);
	puts("PCI mechanism-1 success and syscall failures passed");
	return 0;
}
