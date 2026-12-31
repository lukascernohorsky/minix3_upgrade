#include "fs.h"
#include "inode.h"
#include "super.h"
#include <minix/vfsif.h>
#include <minix/bdev.h>

/*===========================================================================*
 *				fs_mount				     *
 *===========================================================================*/
int fs_mount(dev_t dev, unsigned int flags, struct fsdriver_node *root_node,
	unsigned int *res_flags)
{
/* This function reads the superblock of the partition, gets the root inode
 * and sends back the details of them.
 */
  struct inode *root_ip;
  int r, readonly;

  fs_dev = dev;
  readonly = (flags & REQ_RDONLY) ? 1 : 0;

  /* Open the device the file system lives on. */
  if (bdev_open(fs_dev, readonly ? BDEV_R_BIT : (BDEV_R_BIT|BDEV_W_BIT) ) !=
		OK) {
        return(EINVAL);
  }
  
  /* Fill in the super block. */
  superblock.s_dev = fs_dev;	/* read_super() needs to know which dev */
  r = read_super(&superblock);

  /* Is it recognized as a Minix filesystem? */
  if (r != OK) {
	superblock.s_dev = NO_DEV;
	bdev_close(fs_dev);
	return(r);
  }

  /* clean check: if rw and not clean, switch to readonly */
  if(!(superblock.s_flags & MFSFLAG_CLEAN) && !readonly) {
	if(bdev_close(fs_dev) != OK)
		panic("couldn't bdev_close after found unclean FS");
	readonly = 1;

	if (bdev_open(fs_dev, BDEV_R_BIT) != OK) {
		panic("couldn't bdev_open after found unclean FS");
		return(EINVAL);
  	}
	printf("MFS: WARNING: FS 0x%llx unclean, mounting readonly\n", (unsigned long long)fs_dev);
  }

  if ((r = lmfs_set_blocksize(superblock.s_block_size)) != OK) {
	superblock.s_dev = NO_DEV;
	bdev_close(fs_dev);
	return r;
  }

  /* Compute the current number of used zones, and report it to libminixfs.
   * Note that libminixfs really wants numbers of *blocks*, but this MFS
   * implementation dropped support for differing zone/block sizes a while ago.
   */
  used_zones = superblock.s_zones - count_free_bits(&superblock, ZMAP);

  lmfs_set_blockusage(superblock.s_zones, used_zones);
  
  /* Get the root inode of the mounted file system. */
  if( (root_ip = get_inode(fs_dev, ROOT_INODE)) == NULL)  {
	printf("MFS: couldn't get root inode\n");
	superblock.s_dev = NO_DEV;
	bdev_close(fs_dev);
	return(EINVAL);
  }
  
  if(root_ip->i_mode == 0) {
	printf("%s:%d zero mode for root inode?\n", __FILE__, __LINE__);
	put_inode(root_ip);
	superblock.s_dev = NO_DEV;
	bdev_close(fs_dev);
	return(EINVAL);
  }

  superblock.s_rd_only = readonly;
  
  /* Root inode properties */
  root_node->fn_ino_nr = root_ip->i_num;
  root_node->fn_mode = root_ip->i_mode;
  root_node->fn_size = root_ip->i_size;
  root_node->fn_uid = root_ip->i_uid;
  root_node->fn_gid = root_ip->i_gid;
  root_node->fn_dev = NO_DEV;

  *res_flags = RES_NOFLAGS;

  /* Mark it dirty */
  if(!superblock.s_rd_only) {
	  superblock.s_flags &= ~MFSFLAG_CLEAN;
	  if ((r = write_super(&superblock)) != OK ||
	      (r = fs_flush_device()) != OK) {
		/* Do not admit a filesystem for writes unless the dirty
		 * marker has reached its backing device. No user data
		 * has been changed by this failed mount attempt. */
		printf("MFS: cannot commit dirty superblock (%d)\n", r);
		superblock.s_rd_only = TRUE;
		put_inode(root_ip);
		bdev_close(fs_dev);
		superblock.s_dev = NO_DEV;
		return r;
	  }
  }

  return(r);
}


/*===========================================================================*
 *				fs_mountpt				     *
 *===========================================================================*/
int fs_mountpt(ino_t ino_nr)
{
/* This function looks up the mount point, it checks the condition whether
 * the partition can be mounted on the inode or not. 
 */
  register struct inode *rip;
  int r = OK;
  mode_t bits;
  
  /* Temporarily open the file. */
  if( (rip = get_inode(fs_dev, ino_nr)) == NULL)
	  return(EINVAL);
  
  if(rip->i_mountpoint) r = EBUSY;

  /* It may not be special. */
  bits = rip->i_mode & I_TYPE;
  if (bits == I_BLOCK_SPECIAL || bits == I_CHAR_SPECIAL) r = ENOTDIR;

  put_inode(rip);

  if(r == OK) rip->i_mountpoint = TRUE;

  return(r);
}


/*===========================================================================*
 *				fs_unmount				     *
 *===========================================================================*/
/* Restore the dirty marker after an unsuccessful clean commit or close.
 * The previously synced data is durable; if the dirty marker cannot be
 * re-established, bar ordinary requests until a retry durably restores
 * the dirty marker. Do not rely on VFS having changed its mount flags. */
static void unmount_restore_dirty(void)
{
  int r;

  superblock.s_flags &= ~MFSFLAG_CLEAN;
  if ((r = write_super(&superblock)) != OK ||
      (r = fs_flush_device()) != OK) {
	printf("MFS: unmount rollback failed (%d), recovery required\n", r);
	mfs_recovery_required = 1;
  } else
	mfs_recovery_required = 0;
}

int fs_unmount(void)
{
  int count, r;
  struct inode *rip, *root_ip;

  /* The mount survives every fallible step; keep the root reference
   * until the writes, device flush, clean marker and close succeed. */
  count = 0;
  for (rip = &inode[0]; rip < &inode[NR_INODES]; rip++)
	if (rip->i_count > 0 && rip->i_dev == fs_dev) count += rip->i_count;
  if (count != 1)
	return EBUSY;

  root_ip = find_inode(fs_dev, ROOT_INODE);
  if (!root_ip || root_ip->i_count != 1 || root_ip->i_nlinks == NO_LINK)
	return EIO;

  if ((r = fs_sync()) != OK)
	return r;
  if (IN_ISDIRTY(root_ip))
	return EIO;

  /* All user data and metadata are now written and, for a writable
   * mounted device, flushed. Only then commit the CLEAN marker. */
  if (!superblock.s_rd_only) {
	superblock.s_flags |= MFSFLAG_CLEAN;
	if ((r = write_super(&superblock)) != OK ||
	    (r = fs_flush_device()) != OK) {
		unmount_restore_dirty();
		return r;
	}
  }

  if ((r = lmfs_invalidate(fs_dev)) != OK) {
	if (!superblock.s_rd_only)
		unmount_restore_dirty();
	return r;
  }

  if ((r = bdev_close(fs_dev)) != OK) {
	if (!superblock.s_rd_only)
		unmount_restore_dirty();
	return r;
  }

  /* All data is clean and the root is linked: put_inode cannot need
   * disk I/O. Only now release the remaining reference. */
  put_inode(root_ip);
  superblock.s_dev = NO_DEV;
  return OK;
}
