#!/bin/sh
# Exercise real LMFS buffer acquisition, release and one-use hole publication
# with only the disk, allocator, and VM cache IPC boundaries supplied locally.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#define OK 0
#define NO_DEV 0
#define DEV_RAM 2
#define VMC_NO_INODE ((ino_t)0)
#define VMMC_EVICTED 1
#define VMMC_BLOCK_LOCKED 2
#define VMMC_DIRTY 4
#define VMSF_ONCE 1
#define NORMAL 0
#define NO_READ 1
#define PEEK 2
#define ONE_SHOT 1
#define PAGE_SIZE 4096
#define PROT_READ 1
#define PROT_WRITE 2
#define MAP_PREALLOC 4
#define MAP_ANON 8
#define MAP_FAILED ((void *)-1)
#define BUFHASH(b) 0
#define ASSERT assert
#define MARKCLEAN(bp) ((bp)->lmfs_flags &= ~VMMC_DIRTY)
#define roundup(x,y) ((((x)+(y)-1)/(y))*(y))
#define panic(...) abort()
typedef uint64_t block64_t,u64_t;
struct buf {
    void *data;
    struct buf *lmfs_next,*lmfs_prev,*lmfs_hash;
    dev_t lmfs_dev;
    block64_t lmfs_blocknr;
    char lmfs_count,lmfs_needsetcache;
    size_t lmfs_bytes;
    uint32_t lmfs_flags;
    ino_t lmfs_inode;
    u64_t lmfs_inode_offset;
};
static struct buf store, *buf=&store, *front,*rear;
static struct buf *hash[1], **buf_hash=hash;
static unsigned nr_bufs=1,bufs_in_use;
static size_t fs_block_size=PAGE_SIZE;
static unsigned char payload[PAGE_SIZE];
static int vmcache,alloc_fail,read_status,publish_status,allocs,publishes,unmaps,zero_expected;
#if MINIX_IPC_CONFIG_NATIVE_AMD64
static int map_status,map_calls,probe_no_read;
#endif
static void *test_mmap(void *a,size_t n,int prot,int flag,int fd,off_t off) {
    assert(!a && n==PAGE_SIZE && prot==(PROT_READ|PROT_WRITE) &&
        flag==(MAP_PREALLOC|MAP_ANON) && fd==-1 && !off);
    allocs++; if(alloc_fail)return MAP_FAILED;
    memset(payload,0xc3,sizeof(payload));return payload;
}
#define mmap test_mmap
static int lmfs_isclean(struct buf *bp){return !(bp->lmfs_flags&VMMC_DIRTY);}
static int lmfs_flushdev(dev_t dev){(void)dev;abort();}
static void munmap_t(void *a,int n){assert(a==payload && n==PAGE_SIZE);unmaps++;}
static void free_unused_blocks(void){assert(bufs_in_use==1);}
static void util_stacktrace(void){abort();}
#if MINIX_IPC_CONFIG_NATIVE_AMD64
static int vm_map_cacheblock_status(dev_t dev,u64_t off,ino_t ino,u64_t ino_off,
    uint32_t *flags,size_t n,void **result) {
    (void)dev;(void)off;assert(*flags==VMMC_BLOCK_LOCKED && n==PAGE_SIZE);
    if(probe_no_read) assert(ino==VMC_NO_INODE && ino_off==0);
    map_calls++;
    *result=MAP_FAILED;
    if(map_status==OK) {memset(payload,0x7a,sizeof(payload));*result=payload;}
    return map_status;
}
#else
static void *vm_map_cacheblock(dev_t dev,u64_t off,ino_t ino,u64_t ino_off,uint32_t *flags,size_t n) {
    (void)dev;(void)off;(void)ino;(void)ino_off;assert(*flags==VMMC_BLOCK_LOCKED && n==PAGE_SIZE);
    return MAP_FAILED;
}
#endif
static int vm_set_cacheblock(void *p,dev_t dev,u64_t off,ino_t ino,u64_t ino_off,uint32_t *flags,size_t n,int opts) {
    assert(p==payload && dev==1 && ino==7 && ino_off==0 && !(*flags&VMMC_BLOCK_LOCKED) && n==PAGE_SIZE);
    publishes++;
    if(zero_expected) {
        assert(off>INT64_MAX && opts==VMSF_ONCE);
        for(size_t i=0;i<n;i++)assert(!payload[i]);
    } else assert(off==PAGE_SIZE && !opts && payload[0]==0xab);
    return publish_status;
}
static int read_block(struct buf *bp,size_t n) {
    assert(bp==buf && n==PAGE_SIZE);
    if(read_status){bp->lmfs_dev=NO_DEV;return read_status;}
    memset(bp->data,0xab,n);return OK;
}
static void rm_lru(struct buf *bp);
static int put_block(struct buf *bp,int flags);
C
# Definitions only (the declarations have trailing semicolons).
printf '#if MINIX_IPC_CONFIG_NATIVE_AMD64\n' >> "$work/test.c"
sed -n '/^static int native_lmfs_try_vm_cache(/,/^}/p' minix/lib/libminixfs/cache.c >> "$work/test.c"
printf '#endif\n' >> "$work/test.c"
awk '/^static int lmfs_alloc_block\(.*\)$/ || /^static void (raisecount|lowercount|rm_lru)\(.*\)$/ ||
     /^static int freeblock\(.*\)$/ || /^static struct buf \*find_block\(.*\)$/ ||
     /^static int get_block_ino\(/ || /^static int put_block\(.*\)$/ ||
     /^int lmfs_get_block_ino\(/ || /^int lmfs_put_block_peek\(/ || /^int lmfs_zero_block_ino\(/ {p=1}
     p{print} p&&/^}/{p=0;n++} END{if(n!=11)exit 1}' minix/lib/libminixfs/cache.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void reset(void) {
    memset(buf,0,sizeof(*buf));front=rear=hash[0]=buf;
    bufs_in_use=0;vmcache=1;alloc_fail=read_status=publish_status=allocs=publishes=unmaps=zero_expected=0;
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    map_status=ENOENT;map_calls=probe_no_read=0;
#endif
}
static void idle(void) {assert(!bufs_in_use && !buf->lmfs_count && front==buf && rear==buf &&
        !(buf->lmfs_flags&VMMC_BLOCK_LOCKED) && hash[0]==buf);}
int main(void) {
    for(unsigned i=0;i<32;i++) {
        struct buf *bp=NULL;
        reset();alloc_fail=1;
        assert(lmfs_get_block_ino(&bp,1,1,NORMAL,7,0)==ENOMEM);
        assert(!bp && allocs==2 && !buf->data && !buf->lmfs_bytes && buf->lmfs_dev==NO_DEV);idle();
        alloc_fail=0;read_status=EIO;
        assert(lmfs_get_block_ino(&bp,1,1,NORMAL,7,0)==EIO && !bp);
        assert(!publishes && buf->lmfs_dev==NO_DEV);idle();
        read_status=0;
        assert(lmfs_get_block_ino(&bp,1,1,NORMAL,7,0)==OK && bp==buf);
        assert(lmfs_get_block_ino(&bp,1,2,NORMAL,7,0)==ENOMEM);
        publish_status=ENOMEM;
        assert(lmfs_put_block_peek(bp)==ENOMEM && publishes==1);
        assert(bp->lmfs_needsetcache && bp->data==payload && bp->lmfs_dev==1);idle();
        publish_status=0;
        int oldallocs=allocs;
        assert(lmfs_get_block_ino(&bp,1,1,NORMAL,7,0)==OK && allocs==oldallocs);
        assert(lmfs_put_block_peek(bp)==OK && publishes==2 && !bp->lmfs_needsetcache);idle();
        assert(lmfs_get_block_ino(&bp,1,1,NORMAL,7,0)==OK);
        assert(lmfs_put_block_peek(bp)==OK && publishes==2);idle();
        assert(lmfs_get_block_ino(&bp,1,1,NORMAL,7,0)==OK);
        assert(lmfs_get_block_ino(&bp,1,1,NORMAL,7,0)==OK);
        assert(lmfs_put_block_peek(bp)==EBUSY && bp->lmfs_count==1);
        assert(lmfs_put_block_peek(bp)==OK);idle();
        zero_expected=1;publish_status=EIO;
        assert(lmfs_zero_block_ino(1,7,0)==EIO && buf->lmfs_dev==NO_DEV);
        assert(!buf->lmfs_needsetcache);idle();
        publish_status=0;
        assert(lmfs_zero_block_ino(1,7,0)==OK && buf->lmfs_dev==NO_DEV);idle();
        vmcache=0;assert(lmfs_zero_block_ino(1,7,0)==ENOSYS);idle();
    }
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    for(unsigned i=0;i<32;i++) {
        struct buf *bp=NULL;
        const int transient_errors[]={EBUSY,ENOMEM,EIO,EFAULT};
        for(unsigned j=0;j<sizeof(transient_errors)/sizeof(*transient_errors);j++) {
            int error=transient_errors[j];
            reset();map_status=error;
            assert(lmfs_get_block_ino(&bp,1,1,NORMAL,7,0)==error&&!bp);
            assert(lmfs_get_block_ino(&bp,1,1,PEEK,7,0)==error&&!bp);
            probe_no_read=1;
            assert(lmfs_get_block_ino(&bp,1,1,NO_READ,7,0)==error&&!bp);
            assert(map_calls==3&&!allocs&&!publishes&&!buf->data);idle();
        }
        /* A service without native cache support still uses ordinary I/O. */
        reset();map_status=ENOTSUP;
        assert(lmfs_get_block_ino(&bp,1,1,NORMAL,7,0)==OK&&bp==buf);
        assert(map_calls==1&&allocs==1&&payload[0]==0xab);
        assert(lmfs_put_block_peek(bp)==OK);idle();
        reset();map_status=OK;
        assert(lmfs_get_block_ino(&bp,1,1,NORMAL,7,0)==OK&&bp==buf);
        assert(map_calls==1&&!allocs&&payload[0]==0x7a);
        assert(lmfs_put_block_peek(bp)==OK&&!publishes);idle();
        reset();map_status=OK;probe_no_read=1;
        assert(lmfs_get_block_ino(&bp,1,1,NO_READ,7,0)==OK&&bp==buf);
        assert(map_calls==1&&unmaps==1&&allocs==1&&payload[0]==0xc3);
        payload[0]=0xab;
        assert(lmfs_put_block_peek(bp)==OK&&publishes==1);idle();
    }
    puts("PASS: native LMFS retained-cache status and ordinary fresh overwrite contract (32 lifecycles)");
#endif
    puts("PASS: actual LMFS buffer exhaustion, read and cache-publication failures, retry, and zero hole release (32 lifecycles)");
}
C
for native in 0 1; do
    for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
        ${CC:-cc} -std=gnu99 -Wall -Wextra -Werror -DMINIX_IPC_CONFIG_NATIVE_AMD64="$native" $flags "$work/test.c" -o "$work/test"
        "$work/test"
    done
done
