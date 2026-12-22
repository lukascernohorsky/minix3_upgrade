#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "dma_prdt.h"
int main(void)
{
	struct prdte t[4], saved[4];
	unsigned n=0;
	assert(sizeof(struct prdte)==8);
	memset(t,0xa5,sizeof(t));
	assert(ata_dma_append(t,4,&n,0xfffe,4));
	assert(n==2 && t[0].prdte_base==0xfffe && t[0].prdte_count==2);
	assert(t[1].prdte_base==0x10000 && t[1].prdte_count==2);
	assert(!t[0].prdte_flags && !t[1].prdte_reserved);
	assert(ata_dma_append(t,4,&n,0x20000,65536));
	assert(n==3 && !t[2].prdte_count); /* 64KiB encoding */
	memcpy(saved,t,sizeof(t));
	assert(!ata_dma_append(t,4,&n,0xfffe,4)); /* insufficient PRDT slots */
	assert(n==3 && !memcmp(t,saved,sizeof(t)));
	assert(!ata_dma_append(t,4,&n,0xffffffffU,2));
	assert(!ata_dma_append(t,4,&n,0x100000000ULL,2));
	assert(!ata_dma_append(t,4,&n,0xfffffffeU,4));
	assert(!ata_dma_append(t,4,&n,0x1000,0));
	assert(!ata_dma_append(t,4,&n,0x1001,2));
	assert(!ata_dma_append(t,4,&n,0x1000,3));
	assert(ata_dma_append(t,4,&n,0xfffffffeU,2));
	assert(n==4 && t[3].prdte_base==0xfffffffeU);
	puts("ATA PRDT boundary, address and capacity guards passed");
	return 0;
}
