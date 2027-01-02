#include <sys/cdefs.h>
#include "namespace.h"
#include <lib.h>
#include <minix/u64.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <stdio.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <minix/config.h>
#include <minix/const.h>
#include <minix/type.h>
#include <minix/minlib.h>
#include <minix/partition.h>
#include <sys/ioctl.h>
#include <sys/ioc_disk.h>

#include <unistd.h>

/*================================================================
 *                    minix_sizeup  -  determine device size
 *===============================================================*/
int minix_sizeup(char *device, u64_t *bytes)
{
  int fd, r, saved;
  struct part_geom entry;
  struct stat st;
  u64_t size;

  if ((fd = open(device, O_RDONLY)) == -1)
        return -1;

  /* Regular images have an ordinary file length. A device must supply
   * its geometry; a failed device query is not a zero-sized image. */
  r = fstat(fd, &st);
  if (r == 0) {
        if (S_ISREG(st.st_mode)) {
                if (st.st_size < 0) {
                        errno = EIO;
                        r = -1;
                } else
                        size = (u64_t)st.st_size;
        } else {
                r = ioctl(fd, DIOCGETP, &entry);
                if (r >= 0) {
                        size = entry.size;
                        r = 0;
                }
        }
  }
  saved = errno;
  if (close(fd) < 0 && r == 0)
        return -1;
  if (r < 0) {
        errno = saved;
        return -1;
  }
  *bytes = size;
  return 0;
}
