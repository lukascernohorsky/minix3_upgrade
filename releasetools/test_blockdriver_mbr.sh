#!/bin/sh
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/minix" "$work/machine"
cat > "$work/minix/blockdriver.h" <<'H'
#include <stdint.h>
#include <sys/types.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef uint8_t u8_t;
typedef uint64_t u64_t;
typedef uintptr_t vir_bytes;
typedef struct { vir_bytes iov_addr; size_t iov_size; } iovec_t;
struct device { u64_t dv_base, dv_size; };
struct blockdriver {
 struct device *(*bdr_part)(int);
 ssize_t (*bdr_transfer)(int,int,u64_t,int,iovec_t *,unsigned,int);
};
#define CD_SECTOR_SIZE 2048
#define SECTOR_SIZE 512
#define AC_ALIGN4K 0
#define SELF 0
#define FALSE 0
#define BDEV_NOFLAGS 0
#define alloc_contig(n,a,p) malloc(n)
#define free_contig(p,n) free(p)
H
# Use the actual MINIX on-disk structure and minor numbering.
cp minix/include/arch/i386/include/partition.h "$work/machine/partition.h"
cp minix/include/minix/drvlib.h "$work/minix/drvlib.h"
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <minix/blockdriver.h>
#include <minix/drvlib.h>

static struct device devs[256];
static struct { uint64_t lba; uint8_t sector[2048]; } tables[8];
static unsigned ntables, reads;
static struct device *part(int n) { return n>=0 && n<256 ? &devs[n] : NULL; }
static ssize_t transfer(int n,int write,uint64_t pos,int e,
    iovec_t *iov,unsigned count,int flags)
{
    unsigned i;
    (void)e; (void)flags;
    assert(!write && count==1);
    assert(pos<=devs[n].dv_size && iov->iov_size<=devs[n].dv_size-pos);
    reads++;
    for(i=0;i<ntables;i++)
        if(tables[i].lba==(devs[n].dv_base+pos)/512) {
            memcpy((void *)iov->iov_addr,tables[i].sector,iov->iov_size);
            return iov->iov_size;
        }
    return -1;
}
static struct blockdriver bd={part,transfer};
static void reset(uint64_t sectors) {
    memset(devs,0,sizeof(devs)); memset(tables,0,sizeof(tables));
    ntables=reads=0; devs[0].dv_size=sectors*512;
}
static struct part_entry *table(uint64_t lba) {
    unsigned i=ntables++;
    assert(i<8); tables[i].lba=lba;
    tables[i].sector[510]=0x55; tables[i].sector[511]=0xaa;
    return (struct part_entry *)(void *)(tables[i].sector+PART_TABLE_OFF);
}
/* memcpy for the on-disk unaligned entries */
static void entry(struct part_entry *t,unsigned i,unsigned type,
    uint32_t start,uint32_t count) {
    struct part_entry e={0}; e.sysind=type; e.lowsec=start; e.size=count;
    memcpy((uint8_t *)t+i*sizeof(e),&e,sizeof(e));
}
int main(void) {
    struct part_entry *t;
    reset(10000); t=table(0);
    entry(t,1,0x81,2048,4096); entry(t,0,0x0c,128,64);
    t=table(2048); entry(t,0,0x81,2052,128); entry(t,1,0x81,2200,512);
    partition(&bd,0,P_PRIMARY,0);
    assert(devs[1].dv_base==128*512ULL && devs[2].dv_base==2048*512ULL);
    assert(devs[132].dv_base==2052*512ULL && devs[132].dv_size==128*512ULL);
    assert(devs[133].dv_size==512*512ULL);
    /* Invalidated partition table must invalidate stale subminors. */
    tables[0].sector[510]=0;
    partition(&bd,0,P_PRIMARY,0);
    assert(!devs[1].dv_size && !devs[2].dv_size && !devs[132].dv_size);
    /* 32-bit LBA addition must not wrap on >2 TiB media. */
    reset(UINT64_C(0x100000100)); t=table(0);
    entry(t,0,0x83,0xfffffff0,256);
    entry(t,1,0x83,2,0);
    partition(&bd,0,P_PRIMARY,0);
    assert(devs[2].dv_base==UINT64_C(0xfffffff0)*512 &&
        devs[2].dv_size==256*512ULL);
    reset(1000); t=table(0); entry(t,0,0x83,990,20);
    partition(&bd,0,P_PRIMARY,0); assert(!devs[1].dv_size);
    /* Hybrid GPT must not expose MBR aliases. */
    reset(1000); t=table(0); entry(t,0,0xee,1,999);
    entry(t,1,0x83,32,100);
    partition(&bd,0,P_PRIMARY,0); assert(!devs[1].dv_size && !devs[2].dv_size);
    /* Valid EBR chain. */
    reset(1000); t=table(0); entry(t,0,0x0f,100,800);
    t=table(100); entry(t,0,0x83,4,50); entry(t,1,0x0f,200,600);
    t=table(300); entry(t,0,0x83,4,60);
    partition(&bd,0,P_PRIMARY,0);
    assert(devs[128].dv_base==104*512ULL && devs[129].dv_base==304*512ULL);
    /* A cycle must terminate without publishing partial logical minors. */
    t=(struct part_entry *)(void *)(tables[2].sector+PART_TABLE_OFF);
    entry(t,1,0x0f,200,600); reads=0;
    partition(&bd,0,P_PRIMARY,0);
    assert(reads==3 && !devs[128].dv_size && !devs[129].dv_size);
    /* Out-of-range relative data and EBR link. */
    entry(t,1,0,0,0); entry(t,0,0x83,599,2);
    partition(&bd,0,P_PRIMARY,0);
    assert(!devs[128].dv_size && !devs[129].dv_size);
    entry(t,0,0x83,4,60); entry(t,1,0x0f,799,2);
    partition(&bd,0,P_PRIMARY,0);
    assert(!devs[128].dv_size && !devs[129].dv_size);
    puts("blockdriver MBR regression fixtures passed");
    return 0;
}
C
cc -std=c99 -Wall -Wextra -Werror -I"$work" "$work/test.c" \
    minix/lib/libblockdriver/drvlib.c -o "$work/test"
"$work/test"
