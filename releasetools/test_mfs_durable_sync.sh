#!/bin/sh
# Exercise the real production sync/unmount paths with a faulting block boundary.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
cat >"$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#define OK 0
#define NO_DEV 0
#define NO_LINK 0
#define ROOT_INODE 1
#define MFSFLAG_CLEAN 1
#define NR_INODES 2
#define WRITING 1
#define SELF 42
#define DIOCFLUSH 19
#define REQ_SYNC 10
#define REQ_UNMOUNT 11
#define REQ_NEW_DRIVER 12
#define IN_ISDIRTY(i) ((i)->dirty)
struct inode { unsigned i_count; dev_t i_dev; unsigned i_nlinks; int dirty; };
struct super_block { dev_t s_dev; int s_rd_only; unsigned s_flags; };
static struct inode inode[NR_INODES];
static struct super_block superblock;
static dev_t fs_dev = 123;
static char trace[64];
static unsigned n, fail1, fail2;
static int event(char c) {
    assert(n < sizeof(trace)-1); trace[n++] = c; trace[n] = 0;
    return n == fail1 || n == fail2 ? EIO : OK;
}
static int rw_inode_checked(struct inode *i, int dir) {
    assert(dir == WRITING);
    int r = event('I'); if (!r) i->dirty = 0; return r;
}
static int lmfs_flushall(void) { return event('W'); }
static int write_super(struct super_block *sp) {
    assert(sp == &superblock);
    return event(sp->s_flags & MFSFLAG_CLEAN ? 'C' : 'D');
}
static int bdev_ioctl(dev_t dev, unsigned long req, void *p, int e) {
    assert(dev == fs_dev && req == DIOCFLUSH && !p && e == SELF);
    return event('F');
}
static int lmfs_invalidate(dev_t dev) { assert(dev == fs_dev); return event('V'); }
static int bdev_close(dev_t dev) { assert(dev == fs_dev); return event('X'); }
static struct inode *find_inode(dev_t dev, unsigned nr) {
    assert(dev == fs_dev && nr == ROOT_INODE);
    return inode[0].i_count ? &inode[0] : NULL;
}
static void put_inode(struct inode *i) {
    assert(i == &inode[0] && i->i_count == 1 && !i->dirty && i->i_nlinks);
    i->i_count--; assert(event('R') == OK);
}
C
sed '/^#include/d' minix/fs/mfs/misc.c >>"$tmp/test.c"
sed -n '/^static void unmount_restore_dirty(void)/,$p' minix/fs/mfs/mount.c >>"$tmp/test.c"
cat >>"$tmp/test.c" <<'C'
static void reset(unsigned f1, unsigned f2) {
    n = 0; trace[0] = 0; fail1 = f1; fail2 = f2;
    inode[0] = (struct inode){1, fs_dev, 1, 1};
    inode[1] = (struct inode){0};
    superblock = (struct super_block){fs_dev, 0, 0};
    mfs_recovery_required = 0;
}
static void retained(const char *s, int recover) {
    assert(!strcmp(trace,s));
    assert(superblock.s_dev == fs_dev && inode[0].i_count == 1);
    assert(!(superblock.s_flags & MFSFLAG_CLEAN));
    assert(mfs_recovery_required == recover);
}
int main(void) {
    reset(0,0);
    assert(fs_unmount() == OK && !strcmp(trace,"IWFCFVXR"));
    assert(superblock.s_dev == NO_DEV && !inode[0].i_count);
    assert(superblock.s_flags & MFSFLAG_CLEAN);
    reset(1,0); assert(fs_unmount() == EIO); retained("I",0);
    assert(inode[0].dirty);
    reset(2,0); assert(fs_unmount() == EIO); retained("IW",0);
    reset(3,0); assert(fs_unmount() == EIO); retained("IWF",0);
    reset(4,0); assert(fs_unmount() == EIO); retained("IWFCDF",0);
    reset(5,0); assert(fs_unmount() == EIO); retained("IWFCFDF",0);
    reset(6,0); assert(fs_unmount() == EIO); retained("IWFCFVDF",0);
    reset(7,0); assert(fs_unmount() == EIO); retained("IWFCFVXDF",0);
    reset(5,7); assert(fs_unmount() == EIO); retained("IWFCFDF",1);
    assert(fs_admit_request(99) == EIO);
    assert(fs_admit_request(REQ_SYNC) == OK);
    assert(fs_admit_request(REQ_UNMOUNT) == OK);
    assert(fs_admit_request(REQ_NEW_DRIVER) == OK);
    n=0; fail1=1; fail2=0;
    assert(fs_sync() == EIO && mfs_recovery_required && !strcmp(trace,"D"));
    n=0; fail1=0;
    assert(fs_sync() == OK && !mfs_recovery_required && !strcmp(trace,"DFWF"));
    assert(fs_admit_request(99) == OK);
    reset(0,0); superblock.s_rd_only=1; inode[0].dirty=0;
    assert(fs_unmount()==OK && !strcmp(trace,"WVXR"));
    reset(0,0); inode[0].i_count=2;
    assert(fs_unmount()==EBUSY && n==0);
    reset(0,0); inode[0].i_nlinks=NO_LINK;
    assert(fs_unmount()==EIO && n==0);
    reset(0,0); superblock.s_dev=NO_DEV;
    assert(fs_flush_device()==OK && n==0);
    puts("PASS: actual MFS sync/unmount ordering, dirty marker recovery, retained mount and error paths (fault-injected disk boundary)");
}
C
${CC:-cc} -std=c99 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"

# The partition bootstrap and bytes following the superblock are separate
# on-disk regions. Exercise the actual rw_super with a 4 KiB cache block.
cat >"$tmp/super.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <sys/types.h>
#define OK 0
#define NO_DEV 0
#define NORMAL 0
#define SUPER_BLOCK_BYTES 1024
#define PAGE_SIZE 4096
struct super_block { uint32_t magic; uint16_t s_disk_version; dev_t s_dev; };
struct buf { unsigned char bytes[4096]; } buf;
static int get_status, flush_status, dirty;
static int lmfs_fs_block_size(void) { return sizeof(buf.bytes); }
static int lmfs_get_block(struct buf **p, dev_t dev, unsigned n, int how) {
    assert(dev && !n && how==NORMAL);
    if (!get_status) *p=&buf;
    return get_status;
}
#define b_data(p) ((p)->bytes)
static void lmfs_markdirty(struct buf *p) { assert(p==&buf); dirty++; }
static void put_block(struct buf *p) { assert(p==&buf); }
static int lmfs_flushall(void) { return flush_status; }
#define panic(...) abort()
C
sed -n '/^static int rw_super(/,/^}/p' minix/fs/mfs/super.c >>"$tmp/super.c"
cat >>"$tmp/super.c" <<'C'
int main(void) {
    struct super_block sb={0x12345678,3,7};
    memset(buf.bytes,0xa5,sizeof(buf.bytes));
    get_status=EIO; assert(rw_super(&sb,1)==EIO && !dirty);
    get_status=0; flush_status=EIO;
    assert(rw_super(&sb,1)==EIO && dirty==1);
    for (unsigned i=0;i<1024;i++) assert(buf.bytes[i]==0xa5);
    for (unsigned i=2048;i<4096;i++) assert(buf.bytes[i]==0xa5);
    assert(!memcmp(buf.bytes+1024,&sb,6));
    for (unsigned i=1030;i<2048;i++) assert(buf.bytes[i]==0);
    puts("PASS: real MFS superblock preserves bootstrap and surrounding disk bytes; I/O status propagated");
}
C
${CC:-cc} -std=c99 -Wall -Wextra -Werror -Wno-sign-compare "$tmp/super.c" -o "$tmp/super"
"$tmp/super"
