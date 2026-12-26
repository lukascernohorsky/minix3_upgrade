#ifndef _MINIX_BOOT_PROC_COUNT_H
#define _MINIX_BOOT_PROC_COUNT_H

#include <minix/com.h>
#include <minix/const.h>

/* Number of processes contained in the system image.  This count is
 * independent of the loader's architecture-specific information format. */
#define NR_BOOT_PROCS   (NR_TASKS + LAST_SPECIAL_PROC_NR + 1)

#endif
