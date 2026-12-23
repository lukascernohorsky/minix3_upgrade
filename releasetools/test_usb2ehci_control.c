/* Production EHCI queue builder and completion/activation safety gate. */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "usb2.h"

#define PHYS 0x12345000U
#define TOKEN(off) ((off + USB2_EHCI_TOKEN) / 4)
#define SETUP USB2_EHCI_SETUP_QTD
#define DATA USB2_EHCI_DATA_QTD
#define STATUS USB2_EHCI_STATUS_QTD

static struct usb2_ehci_page page;
static uint32_t regs[1024], pci;
static int io_failure;

static int rd(void *ctx, unsigned off, unsigned width, uint32_t *v)
{
	(void)ctx;
	assert(width == 4 && !(off & 3) && off/4 < 1024);
	if (io_failure)
		return -1;
	*v = regs[off/4];
	return 0;
}
static int wr(void *ctx, unsigned off, unsigned width, uint32_t v)
{
	(void)ctx; (void)off; (void)width; (void)v;
	assert(!"preparation must never publish an address or activate DMA");
	return -1;
}
static int cr(void *ctx, unsigned off, unsigned width, uint32_t *v)
{
	(void)ctx;
	assert(off == 4 && width == 2);
	*v = pci;
	return 0;
}
static int delay(void *ctx)
{
	(void)ctx;
	assert(!"preparation is read-only and needs no delay");
	return -1;
}
static void init(void)
{
	memset(regs, 0, sizeof(regs));
	regs[0] = 0x01000020;
	regs[1] = 0x3012;
	regs[0x24/4] = 0x1000;
	regs[0x64/4] = 0x1005;
	pci = 2;
	io_failure = 0;
}
static void builder(void)
{
	uint8_t *setup = (uint8_t *)&page + USB2_EHCI_SETUP_BUF;
	uint8_t *data = (uint8_t *)&page + USB2_EHCI_DATA_BUF;
	unsigned i;
	const uint8_t expected[] = {0x80,6,0,1,0,0,18,0};
	const uint8_t address[] = {0,5,127,0,0,0,0,0};
	memset(&page, 0xa5, sizeof(page));
	assert(usb2_ehci_build(&page,PHYS,USB2_GET_DESCRIPTOR,0,0)==USB2_OK);
	assert(page.word[0] == (PHYS|2));
	assert(page.word[1] == (64U<<16|1U<<15|1U<<14|2U<<12));
	assert(page.word[2] == 1U<<30 && !page.word[3]);
	assert(page.word[4] == PHYS+SETUP && page.word[5]==1 && !page.word[6]);
	assert(page.word[SETUP/4] == PHYS+DATA && page.word[SETUP/4+1]==1);
	assert(page.word[TOKEN(SETUP)] == (8U<<16|3U<<10|2U<<8|0x80));
	assert(page.word[SETUP/4+3]==PHYS+USB2_EHCI_SETUP_BUF);
	assert(page.word[DATA/4]==PHYS+STATUS && page.word[DATA/4+1]==PHYS+STATUS);
	assert(page.word[TOKEN(DATA)]==(1U<<31|18U<<16|3U<<10|1U<<8|0x80));
	assert(page.word[DATA/4+3]==PHYS+USB2_EHCI_DATA_BUF);
	assert(page.word[STATUS/4]==1 && page.word[STATUS/4+1]==1);
	assert(page.word[TOKEN(STATUS)] == (1U<<31|1U<<15|3U<<10|0x80));
	assert(!memcmp(setup,expected,sizeof(expected)));
	for(i=0;i<18;i++) assert(!data[i]);
	for(i=4;i<13;i++) {
		assert(!page.word[SETUP/4+i] && !page.word[DATA/4+i]);
		assert(!page.word[STATUS/4+i]);
	}
	assert(usb2_ehci_complete(&page,PHYS,USB2_GET_DESCRIPTOR,0,0)==USB2_PENDING);
	page.word[TOKEN(SETUP)] &= ~0x7fff0080U;
	page.word[TOKEN(DATA)] &= ~0x7fff0080U;
	page.word[TOKEN(STATUS)] &= ~0x80U;
	assert(usb2_ehci_complete(&page,PHYS,USB2_GET_DESCRIPTOR,0,0)==USB2_TRANSFER);
	data[0]=18; data[1]=1; data[7]=64; data[17]=1;
	assert(usb2_ehci_complete(&page,PHYS,USB2_GET_DESCRIPTOR,0,0)==USB2_OK);
	page.word[TOKEN(DATA)] |= 1U<<16;
	assert(usb2_ehci_complete(&page,PHYS,USB2_GET_DESCRIPTOR,0,0)==USB2_TRANSFER);
	page.word[TOKEN(DATA)] &= ~(1U<<16);
	page.word[TOKEN(STATUS)] |= 0x40;
	assert(usb2_ehci_complete(&page,PHYS,USB2_GET_DESCRIPTOR,0,0)==USB2_TRANSFER);

	assert(usb2_ehci_build(&page,PHYS,USB2_SET_ADDRESS,0,127)==USB2_OK);
	assert(!memcmp(setup,address,sizeof(address)));
	assert(page.word[SETUP/4]==PHYS+STATUS);
	assert(page.word[TOKEN(STATUS)]==(1U<<31|1U<<15|3U<<10|1U<<8|0x80));
	for(i=0;i<13;i++) assert(!page.word[DATA/4+i]);
	assert(usb2_ehci_complete(&page,PHYS,USB2_SET_ADDRESS,0,127)==USB2_PENDING);
	page.word[TOKEN(SETUP)] &= ~0x7fff0080U;
	page.word[TOKEN(STATUS)] &= ~0x80U;
	assert(usb2_ehci_complete(&page,PHYS,USB2_SET_ADDRESS,0,127)==USB2_OK);
	/* Regression: zero/unsubmitted memory has zero completion status
	 * but is not a valid submission. Reject mismatched intent and links. */
	assert(usb2_ehci_complete(&page,PHYS,USB2_SET_ADDRESS,0,126)==USB2_TRANSFER);
	assert(usb2_ehci_complete(&page,PHYS+4096,USB2_SET_ADDRESS,0,127)==USB2_TRANSFER);
	page.word[SETUP/4] = 1;
	assert(usb2_ehci_complete(&page,PHYS,USB2_SET_ADDRESS,0,127)==USB2_TRANSFER);
	memset(&page,0,sizeof(page));
	assert(usb2_ehci_complete(&page,PHYS,USB2_SET_ADDRESS,0,127)==USB2_TRANSFER);
	assert(usb2_ehci_complete(&page,PHYS,USB2_GET_DESCRIPTOR,0,0)==USB2_TRANSFER);
	assert(usb2_ehci_build(&page,PHYS,USB2_GET_DESCRIPTOR,1,0)==USB2_OK);
	assert((page.word[1]&127)==1);
	assert(usb2_ehci_build(&page,PHYS+1,USB2_GET_DESCRIPTOR,0,0)==USB2_INVALID);
	assert(usb2_ehci_build(&page,0,USB2_GET_DESCRIPTOR,0,0)==USB2_INVALID);
	assert(usb2_ehci_build(&page,PHYS,USB2_GET_DESCRIPTOR,128,0)==USB2_INVALID);
	assert(usb2_ehci_build(&page,PHYS,USB2_GET_DESCRIPTOR,0,1)==USB2_INVALID);
	assert(usb2_ehci_build(&page,PHYS,USB2_SET_ADDRESS,0,0)==USB2_INVALID);
	assert(usb2_ehci_build(&page,PHYS,USB2_SET_ADDRESS,0,128)==USB2_INVALID);
	assert(usb2_ehci_build(&page,PHYS,USB2_SET_ADDRESS,1,2)==USB2_INVALID);
	assert(usb2_ehci_build(&page,0xfffff000U,USB2_GET_DESCRIPTOR,0,0)==USB2_OK);
}

int main(void)
{
	struct usb2_bus b={NULL,rd,wr,cr,wr,delay};
	builder();
	init();
	assert(usb2_ehci_prepare(&b,4096,1,&page,PHYS)==USB2_OK);
	assert(usb2_ehci_complete(&page,PHYS,USB2_GET_DESCRIPTOR,0,0)==USB2_PENDING);
	pci |=4;
	assert(usb2_ehci_prepare(&b,4096,1,&page,PHYS)==USB2_PORT_BUSY);
	init(); regs[0x20/4]=0x20;
	assert(usb2_ehci_prepare(&b,4096,1,&page,PHYS)==USB2_PORT_BUSY);
	init(); regs[0x24/4]=0x9000;
	assert(usb2_ehci_prepare(&b,4096,1,&page,PHYS)==USB2_PORT_BUSY);
	init(); regs[0x28/4]=1;
	assert(usb2_ehci_prepare(&b,4096,1,&page,PHYS)==USB2_PORT_BUSY);
	init(); regs[0x64/4]=0x1001;
	assert(usb2_ehci_prepare(&b,4096,1,&page,PHYS)==USB2_PORT_BUSY);
	init(); regs[0x68/4]=0x1005;
	assert(usb2_ehci_prepare(&b,4096,1,&page,PHYS)==USB2_PORT_BUSY);
	init(); regs[0x64/4]|=0x2000;
	assert(usb2_ehci_prepare(&b,4096,1,&page,PHYS)==USB2_PORT_BUSY);
	init(); io_failure=1;
	assert(usb2_ehci_prepare(&b,4096,1,&page,PHYS)==USB2_IO);
	init(); assert(usb2_ehci_prepare(&b,4096,3,&page,PHYS)==USB2_INVALID);
	puts("EHCI GET_DESCRIPTOR/SET_ADDRESS queue and DMA-disabled gate passed");
	return 0;
}
