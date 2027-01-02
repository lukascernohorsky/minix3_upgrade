#include "fs.h"
#include "inode.h"
#include "clean.h"
#include "super.h"
#include <minix/bdev.h>
#include <sys/ioc_disk.h>
#include <minix/vfsif.h>

int mfs_recovery_required;

int fs_admit_request(unsigned int request)
{
  if (!mfs_recovery_required || request == REQ_SYNC ||
      request == REQ_UNMOUNT || request == REQ_NEW_DRIVER)
	return OK;
  return EIO;
}

/*===========================================================================*
 *				fs_sync					     *
 *===========================================================================*/
int fs_flush_device(void)
{
  if (superblock.s_dev == NO_DEV || superblock.s_rd_only)
	return OK;

  return bdev_ioctl(superblock.s_dev, DIOCFLUSH, NULL, SELF);
}

int fs_sync(void)
{
/* Perform the sync() system call.  Flush all the tables. 
 * The order in which the various tables are flushed is critical.  The
 * blocks must be flushed last, since rw_inode() leaves its results in
 * the block cache.
 */
  struct inode *rip;
  int r;

  /* A failed rollback may have left the on-disk CLEAN bit set. No
   * ordinary request is admitted until the dirty marker is durable. */
  if (mfs_recovery_required) {
	superblock.s_flags &= ~MFSFLAG_CLEAN;
	if ((r = write_super(&superblock)) != OK ||
	    (r = fs_flush_device()) != OK)
		return r;
	mfs_recovery_required = 0;
  }

  /* Write all the dirty inodes to the disk. */
  for(rip = &inode[0]; rip < &inode[NR_INODES]; rip++)
	  if (rip->i_count > 0 && IN_ISDIRTY(rip) &&
	      (r = rw_inode_checked(rip, WRITING)) != OK)
		return r;

  /* Write all the dirty blocks to the disk. */
  if ((r = lmfs_flushall()) != OK)
	return r;

  /* A successful transfer is not necessarily durable on a SATA disk:
   * require the actual driver to complete its device flush. */
  return fs_flush_device();
}
