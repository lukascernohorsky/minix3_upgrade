#!/bin/sh
# Execute the actual shared LMFS scatter/flush/eviction routines. Only disk
# I/O and memory-unmapping boundaries are inert; no target disk is accessed.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <inttypes.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/sysmacros.h>
/* MINIX service errno values are negative. */
#undef EIO
#undef EBUSY
#define EIO (-5)
#define EBUSY (-16)
#define OK 0
#define NO_DEV ((dev_t)0)
#define VMMC_EVICTED 0x4
#define WRITING 1
#define READING 0
#define PAGE_SIZE 4096
#define NR_IOREQS 8
#define LMFS_MAX_PREFETCH 8
#define BDEV_NOFLAGS 0
#define howmany(x,y) (((x)+(y)-1)/(y))
#define ASSERT assert
#define panic(...) do {fprintf(stderr,__VA_ARGS__); abort();} while(0)
typedef uintptr_t vir_bytes;
typedef struct {vir_bytes iov_addr, iov_size;} iovec_t;
struct buf {void *data; dev_t lmfs_dev; uint64_t lmfs_blocknr;
  size_t lmfs_bytes; int lmfs_count, dirty; unsigned lmfs_flags;};
typedef struct buf *noxfer_buf_ptr_t;
static struct buf store[4], *buf=store;
static unsigned char data[4][PAGE_SIZE];
static const size_t fs_block_size=PAGE_SIZE;
static unsigned nr_bufs=4, bufs_in_use;
static int responses[3], calls[3], unmapped, invalidated, resized, vm_status;
static int lmfs_isclean(struct buf *bp){return !bp->dirty;}
#define MARKCLEAN(bp) ((bp)->dirty=0)
static void lmfs_put_block(struct buf *bp) {assert(bp->lmfs_count==1); bp->lmfs_count=0; --bufs_in_use;}
static void munmap_t(void *a,int len) {assert(a && len==PAGE_SIZE); ++unmapped;}
static int vm_clear_cache(dev_t dev) {assert(dev!=NO_DEV); ++invalidated; return vm_status;}
static void lmfs_change_blockusage(int delta) {assert(delta==0); ++resized;}
static int io(dev_t dev, off_t pos, iovec_t *iov, unsigned n, int flags) {
  unsigned d=minor(dev); size_t bytes=0;
  assert(d>0 && d<3 && pos>=0 && pos%PAGE_SIZE==0 && flags==BDEV_NOFLAGS);
  for(unsigned i=0;i<n;++i){assert(iov[i].iov_addr && iov[i].iov_size<=PAGE_SIZE);bytes+=iov[i].iov_size;}
  ++calls[d]; return responses[d]==-999 ? (int)bytes : responses[d];
}
#define bdev_scatter io
#define bdev_gather io
C
# Extract definitions, not declarations. Preserve function bodies verbatim.
awk '
  /^static void sort_blocks\(/ || /^static int rw_scattered\(/ ||
  /^int lmfs_invalidate\(/ || /^int lmfs_flushdev\(/ || /^static int flush_all_dirty\(void\)$/ ||
  /^int lmfs_flushall\(/ || /^static int freeblock\(struct buf \*bp\)$/ {
      if ($0 ~ /^static int freeblock/) { next }
      p=1
  }
  p{print}
  p&&/^}/{p=0;n++}
  END{if(n!=6)exit 1}
' minix/lib/libminixfs/cache.c >> "$work/test.c"
awk '/^static int freeblock\(struct buf \*bp\)$/{p=1}p{print}p&&/^}/{p=0;n++}END{if(n!=1)exit 1}' minix/lib/libminixfs/cache.c >> "$work/test.c"
awk 'last=="int" && /^lmfs_bflush\(dev_t dev\)/{print last;p=1}p{print}p&&/^}/{p=0;n++}{last=$0}END{if(n!=1)exit 1}' minix/lib/libminixfs/bio.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
#define __unused __attribute__((unused))
typedef struct {struct {dev_t device;} m_vfs_fs_flush;} message;
struct fsdriver {int (*fdr_sync)(void); int (*fdr_bflush)(dev_t);};
C
awk 'last=="int" && /^fsdriver_(sync|flush)\(/{print last;p=1}p{print}p&&/^}/{p=0;n++}{last=$0}END{if(n!=2)exit 1}' minix/lib/libfsdriver/call.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void reset(void) {
  memset(calls,0,sizeof(calls)); unmapped=invalidated=resized=bufs_in_use=vm_status=0;
  responses[1]=responses[2]=-999;
  for(unsigned i=0;i<4;i++) {
    store[i]=(struct buf){.data=data[i],.lmfs_dev=makedev(1,i<3?1:2),
      .lmfs_blocknr=i,.lmfs_bytes=PAGE_SIZE,.dirty=1};
    memset(data[i],(int)(i+1),PAGE_SIZE);
  }
}
static void unchanged(unsigned i) {
  assert(store[i].lmfs_dev==makedev(1,i<3?1:2));
  assert(store[i].dirty && store[i].data==data[i] && store[i].lmfs_bytes==PAGE_SIZE);
  for(unsigned j=0;j<PAGE_SIZE;++j) assert(data[i][j]==i+1);
}
int main(void) {
  reset(); responses[1]=-9;
  assert(lmfs_flushall()==-9 && calls[1]==1 && calls[2]==1 && resized==0);
  unchanged(0); unchanged(1); unchanged(2); assert(lmfs_isclean(&store[3]));
  responses[1]=-999;
  assert(lmfs_flushall()==OK && resized==1);
  for(unsigned i=0;i<4;++i)assert(lmfs_isclean(&store[i]));

  reset(); responses[1]=PAGE_SIZE+7;
  assert(lmfs_flushdev(store[0].lmfs_dev)==EIO && calls[1]==1);
  assert(lmfs_isclean(&store[0])); unchanged(1);unchanged(2);
  responses[1]=-999;
  assert(lmfs_flushdev(store[1].lmfs_dev)==OK && lmfs_isclean(&store[1]) && lmfs_isclean(&store[2]));

  reset(); responses[1]=0;
  assert(freeblock(&store[0])==EIO && unmapped==0); unchanged(0);
  assert(lmfs_bflush(store[0].lmfs_dev)==EIO && invalidated==0); unchanged(0);
  responses[1]=-999;
  assert(freeblock(&store[0])==OK && unmapped==1 && store[0].lmfs_dev==NO_DEV && !store[0].data);
  assert(lmfs_bflush(store[1].lmfs_dev)==OK && invalidated==1);

  reset(); store[1].lmfs_count=1; bufs_in_use=1;
  assert(lmfs_flushdev(store[1].lmfs_dev)==EBUSY);
  unchanged(1);assert(lmfs_isclean(&store[0]) && lmfs_isclean(&store[2]));
  reset(); responses[1]=4*PAGE_SIZE;
  assert(lmfs_flushdev(store[0].lmfs_dev)==EIO);unchanged(0);unchanged(1);unchanged(2);

  reset(); responses[1]=-9;
  struct fsdriver fs={.fdr_sync=lmfs_flushall,.fdr_bflush=lmfs_bflush};
  message in={.m_vfs_fs_flush.device=store[0].lmfs_dev},out={0};
  assert(fsdriver_sync(&fs,&in,&out)==-9);
  assert(fsdriver_flush(&fs,&in,&out)==-9 && invalidated==0);
  unchanged(0);
  responses[1]=-999;
  assert(fsdriver_sync(&fs,&in,&out)==OK);
  assert(fsdriver_flush(&fs,&in,&out)==OK && invalidated==1);

  reset();
  assert(lmfs_invalidate(store[0].lmfs_dev)==EBUSY && !unmapped && !invalidated);
  unchanged(0);
  assert(lmfs_flushdev(store[0].lmfs_dev)==OK);
  store[1].lmfs_count=1;
  assert(lmfs_invalidate(store[0].lmfs_dev)==EBUSY && !unmapped && !invalidated);
  store[1].lmfs_count=0; vm_status=EIO;
  assert(lmfs_invalidate(store[0].lmfs_dev)==EIO && !unmapped && invalidated==1);
  assert(store[0].data==data[0] && store[1].data==data[1] && store[2].data==data[2]);
  vm_status=OK; store[1].lmfs_flags=VMMC_EVICTED;
  assert(lmfs_invalidate(store[0].lmfs_dev)==OK && unmapped==2 && invalidated==2);
  assert(!store[0].data && !store[1].data && !store[2].data && store[3].data==data[3]);

  puts("PASS: actual LMFS writeback preserves failed/partial dirty blocks, retries, and reports errors");
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror -Wno-unused-parameter "$work/test.c" -o "$work/test"
"$work/test"
