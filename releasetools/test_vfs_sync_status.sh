#!/bin/sh
# Actual shared VFS sync/fsync routines, inert mount and FS IPC boundaries.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <sys/types.h>
#include <sys/stat.h>
#define DIOCFLUSH 0x1234
#define S_IFBLK 0060000
#define OK 0
#define NO_DEV ((dev_t)0)
#define NONE (-1)
#define NR_MNTS 4
#define VMNT_READ 1
#define VNODE_READ 2
struct vnode { dev_t v_dev, v_sdev; int v_bfs_e; mode_t v_mode; };
struct filp { struct vnode *filp_vno; };
struct vmnt { dev_t m_dev; int m_fs_e; struct vnode *m_root_node; };
static struct vnode nodes[3]={{.v_dev=1},{.v_dev=2},{.v_dev=3}};
static struct vmnt vmnt[NR_MNTS]={
  {1,10,&nodes[0]},{2,11,&nodes[1]},{3,12,&nodes[2]},{0,NONE,NULL}
};
static struct filp file={&nodes[1]};
static struct {struct {int fd;} m_lc_vfs_fsync;} job_m_in;
static int lock_fail=-1, sync_fail=-1, err_code=EBADF, badfd;
static unsigned lock_mask, unlock_mask, sync_mask, filp_locks, filp_unlocks;
static int bsf, ioctl_calls, ioctl_status, who_e=15;
static void lock_bsf(void) {assert(!bsf && filp_locks==1 && !filp_unlocks); bsf=1;}
static void unlock_bsf(void) {assert(bsf); bsf=0;}
static int bdev_ioctl(dev_t d,int ep,unsigned long req,unsigned long arg) {
  assert(bsf && d==8 && ep==who_e && req==DIOCFLUSH && arg==0);
  assert(sync_mask==4); ++ioctl_calls; return ioctl_status;
}
static int lock_vmnt(struct vmnt *p,int mode) {
  unsigned i=(unsigned)(p-vmnt); assert(i<NR_MNTS && mode==VMNT_READ);
  assert(!(lock_mask&(1u<<i))); lock_mask|=1u<<i;
  return (int)i==lock_fail ? EBUSY : OK;
}
static void unlock_vmnt(struct vmnt *p) {
  unsigned i=(unsigned)(p-vmnt); assert((int)i!=lock_fail);
  assert((lock_mask&(1u<<i)) && !(unlock_mask&(1u<<i))); unlock_mask|=1u<<i;
}
static int req_sync(int ep) {
  unsigned i=(unsigned)(ep-10); assert(i<3);
  assert(bsf || ((lock_mask&(1u<<i)) && !(unlock_mask&(1u<<i))));
  sync_mask|=1u<<i;
  return ep==sync_fail ? EIO : OK;
}
static struct filp *get_filp(int fd,int mode) {
  assert(fd==7 && mode==VNODE_READ);
  if(badfd)return NULL;
  ++filp_locks; return &file;
}
static void unlock_filp(struct filp *p) {assert(p==&file); ++filp_unlocks;}
C
awk '/^int do_sync\(void\)/ {p=1} /^int do_fsync\(void\)/ {p=1} p{print} p&&/^}/{p=0;n++} END{if(n!=2)exit 1}' minix/servers/vfs/misc.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void reset(void) {
  lock_fail=sync_fail=-1; lock_mask=unlock_mask=sync_mask=0;
  filp_locks=filp_unlocks=0; badfd=0; job_m_in.m_lc_vfs_fsync.fd=7;
  bsf=ioctl_calls=ioctl_status=0; nodes[1].v_mode=0;
  nodes[1].v_sdev=8; nodes[1].v_bfs_e=12;
}
int main(void) {
  reset(); assert(do_sync()==OK && sync_mask==7 && lock_mask==15 && unlock_mask==15);
  reset(); sync_fail=10; assert(do_sync()==EIO && sync_mask==7 && unlock_mask==15);
  reset(); lock_fail=1; assert(do_sync()==EBUSY && sync_mask==5 && lock_mask==15 && unlock_mask==13);
  reset(); sync_fail=10; lock_fail=1; assert(do_sync()==EIO && sync_mask==5 && unlock_mask==13);
  reset(); assert(do_fsync()==OK && sync_mask==2 && unlock_mask==2 && filp_locks==1 && filp_unlocks==1);
  reset(); sync_fail=11; assert(do_fsync()==EIO && sync_mask==2 && unlock_mask==2);
  reset(); lock_fail=1; assert(do_fsync()==EBUSY && sync_mask==0 && unlock_mask==0);
  reset(); badfd=1; assert(do_fsync()==EBADF && lock_mask==0);
  reset(); nodes[1].v_mode=S_IFBLK;
  assert(do_fsync()==OK && sync_mask==4 && !lock_mask && ioctl_calls==1 && !bsf && filp_unlocks==1);
  reset(); nodes[1].v_mode=S_IFBLK; sync_fail=12;
  assert(do_fsync()==EIO && sync_mask==4 && !ioctl_calls && !bsf && filp_unlocks==1);
  reset(); nodes[1].v_mode=S_IFBLK; ioctl_status=EIO;
  assert(do_fsync()==EIO && ioctl_calls==1 && !bsf && filp_unlocks==1);
  reset(); nodes[1].v_mode=S_IFBLK; nodes[1].v_bfs_e=NONE;
  assert(do_fsync()==ENXIO && !ioctl_calls && !sync_mask && !bsf && filp_unlocks==1);
  puts("PASS: actual VFS sync preserves the first error and fsync returns the filesystem IPC error");
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror "$work/test.c" -o "$work/test"
"$work/test"
