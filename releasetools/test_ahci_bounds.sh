#!/bin/sh
# Exercise real AHCI transfer-vector preparation with mocked VM mapping.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
src="$root/minix/drivers/storage/ahci"
awk '/^static int setup_prdt\(/ { on=1 }
     on { print }
     on && /^}/ { exit }' "$src/ahci.c" > "$tmp/prdt.inc"
cat > "$tmp/test.c" <<'EOT'
#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "ahci_bounds.h"
#define OK 0
#define EINVAL (-22)
#define ENOMEM (-12)
#define NR_PRDS 66
#define MAX_PRD_BYTES (1U<<22)
#define SELF (-1)
#define VUA_READ 1
#define VUA_WRITE 2
#define MIN(a,b) ((a)<(b)?(a):(b))
#define dprintf(...) ((void)0)
typedef int endpoint_t;
typedef uintptr_t vir_bytes;
typedef int32_t cp_grant_id_t;
typedef struct { uintptr_t iov_addr; size_t iov_size; } iovec_t;
struct vumap_vir { union { uintptr_t vv_addr; cp_grant_id_t vv_grant; }; size_t vv_size; };
typedef struct { uintptr_t vp_addr; size_t vp_size; } prd_t;
struct port_state { unsigned sector_size; uintptr_t pad_phys; };
static size_t alloc_size;
static int partial, alloc_fail, odd_address, wrong_length, split, mapping_error;
static int mapping_capacity, mapping_direction, mapping_calls;
static uintptr_t mapped_address;
static cp_grant_id_t mapped_grant;
static int port_get_padbuf(struct port_state *ps, size_t size)
{
	alloc_size=size;
	if (alloc_fail) return ENOMEM;
	ps->pad_phys=0x20000;
	return OK;
}
static int sys_vumap(endpoint_t ep, struct vumap_vir *v, int n,
    int off, int access, prd_t *p, int *count)
{
	int used = 0;
	(void)off;
	mapping_calls++;
	if (ep == SELF) mapped_address = v[0].vv_addr;
	else mapped_grant = v[0].vv_grant;
	mapping_capacity = *count;
	mapping_direction = access;
	assert(n > 0 && *count > 0);
	if (mapping_error) return ENOMEM;
	for (int i=0; i<n; i++) {
		size_t bytes = v[i].vv_size - wrong_length;
		if (split && bytes > 2) {
			assert(used + 2 <= *count);
			p[used].vp_addr=0x100000+(unsigned)used*4096 + odd_address;
			p[used++].vp_size=2;
			bytes -= 2;
		}
		assert(used < *count);
		p[used].vp_addr=0x100000+(unsigned)used*4096 + odd_address;
		p[used++].vp_size=bytes;
	}
	*count = used - partial;
	return OK;
}
#include "prdt.inc"
int main(void)
{
	struct port_state ps={512,0};
	iovec_t v[2]={{0,2},{0,2}};
	prd_t prdt[NR_PRDS];
	uint8_t upper[4]={0xff,0xff,0xff,0xff};
	assert(ahci_be32(upper)==UINT32_MAX);
	assert(ahci_bit(31)==UINT32_C(0x80000000));
	assert(ahci_bit(32)==0);
	assert(ahci_dma_range(0x1000,4096,4194304));
	assert(ahci_pci_class_valid(0x01060100));
	assert(ahci_pci_class_valid(0x010601ff));
	assert(!ahci_pci_class_valid(0x01060001));
	assert(!ahci_pci_class_valid(0x02000000));
	assert(!ahci_pci_class_valid(UINT32_MAX));
	assert(ahci_dma_aligned(0x1000,4096,4194304,4096));
	assert(!ahci_dma_aligned(0x1002,4096,4194304,4096));
	assert(!ahci_dma_aligned(0x1000,4096,4194304,0));
	assert(!ahci_dma_aligned(UINT32_MAX-1,4,4194304,2));
	assert(ahci_dma_aligned(0x1002,512,4194304,2));
	assert(!ahci_dma_range(UINT32_MAX-1,4,4194304));
	assert(!ahci_dma_range(0,4096,4194304));
	assert(ahci_port_mask_valid(0x80000000U,32));
	assert(!ahci_port_mask_valid(0x80000000U,31));
	assert(ahci_capacity_valid(1000,512,512,4194304));
	assert(!ahci_capacity_valid(0,512,512,4194304));
	assert(!ahci_capacity_valid(1,0,0,4194304));
	assert(!ahci_capacity_valid(UINT64_MAX,512,512,4194304));
	assert(!ahci_capacity_valid(1,UINT64_C(0x100000000),512,4194304));
	assert(!ahci_capacity_valid(1,513,512,4194304));
	assert(!ahci_partition_valid(100,90,20));
	assert(ahci_partition_valid(100,90,10));
	memset(prdt,0,sizeof(prdt));
	/* No leading padding: a short read still needs allocated trailing DMA. */
	assert(setup_prdt(&ps,SELF,v,1,2,0,0,prdt)==2);
	assert(alloc_size==1024 && prdt[1].vp_addr==ps.pad_phys);
	assert(prdt[1].vp_size==510);
	/* A four-byte read spanning two sectors requires over one sector of padding. */
	alloc_size=0;
	assert(setup_prdt(&ps,SELF,v,2,4,510,0,prdt)==4);
	assert(alloc_size==1024 && prdt[0].vp_size==510);
	assert(mapping_capacity==NR_PRDS-2 && mapping_direction==VUA_WRITE);
	assert(prdt[3].vp_addr==ps.pad_phys+510 && prdt[3].vp_size==510);
	assert(prdt[3].vp_addr+prdt[3].vp_size<=ps.pad_phys+alloc_size);
	assert(ahci_trailing(520,0,522)==518);
	alloc_fail=1;
	assert(setup_prdt(&ps,SELF,v,1,2,0,0,prdt)==ENOMEM);
	alloc_fail=0; partial=1;
	assert(setup_prdt(&ps,SELF,v,2,4,510,0,prdt)==EINVAL);
	partial=0; odd_address=1;
	assert(setup_prdt(&ps,SELF,v,2,4,510,0,prdt)==EINVAL);
	odd_address=0; wrong_length=1;
	assert(setup_prdt(&ps,SELF,v,2,4,510,0,prdt)==EINVAL);
	wrong_length=0;
	/* Ordinary fragmented pages from one authorized virtual buffer. */
	v[0].iov_size=512; split=1;
	assert(setup_prdt(&ps,SELF,v,1,512,0,1,prdt)==2);
	assert(mapping_direction==VUA_READ && mapping_capacity==NR_PRDS);
	assert(prdt[0].vp_size==2 && prdt[1].vp_size==510);
	assert(setup_prdt(&ps,SELF,v,1,512,0,0,prdt)==2);
	assert(mapping_direction==VUA_WRITE);
	partial=1;
	assert(setup_prdt(&ps,SELF,v,1,512,0,0,prdt)==EINVAL);
	partial=0; split=0; mapping_error=1;
	assert(setup_prdt(&ps,SELF,v,1,512,0,0,prdt)==ENOMEM);
	mapping_error=0;
	/* A SELF partition-buffer address is not a grant. Preserve all
	 * 64 address bits while retaining the existing physical DMA bounds. */
	v[0].iov_addr=(uintptr_t)UINT64_C(0x123456789000);
	assert(setup_prdt(&ps,SELF,v,1,512,0,0,prdt)==1);
	assert(mapped_address==v[0].iov_addr);
	v[0].iov_addr=(uintptr_t)INT32_MAX;
	assert(setup_prdt(&ps,42,v,1,512,0,0,prdt)==1 && mapped_grant==INT32_MAX);
	int before=mapping_calls;
	v[0].iov_addr=(uintptr_t)INT32_MAX+1;
	assert(setup_prdt(&ps,42,v,1,512,0,0,prdt)==EINVAL && mapping_calls==before);
	if (sizeof(uintptr_t)>4) {
		v[0].iov_addr=(uintptr_t)UINT64_C(0x100000001);
		assert(setup_prdt(&ps,42,v,1,512,0,0,prdt)==EINVAL && mapping_calls==before);
	}
	puts("AHCI capacity, NCQ mask, padding, native address width and exact mapped-span fixtures passed");
	return 0;
}
EOT
${CC:-cc} -std=c99 -O1 -Wall -Wextra -Werror -Wno-unused-parameter \
    -fsanitize=undefined -fno-sanitize-recover=all -I"$src" -I"$tmp" \
    "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
# Only commands actually declared NCQ may set SACT.
sed -n '/^static void port_issue(/,/^}/p' "$src/ahci.c" |
    grep -q 'if (ps->flags & FLAG_NCQ_MODE)'
# Preserve the existing bounds fixtures, then exercise the normal force-write
# request/flush contract and complete target source compilation.
sh "$root/releasetools/test_ahci_forcewrite.sh"
