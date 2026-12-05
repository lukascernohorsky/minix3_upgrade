/* $NetBSD: rmd160.h,v 1.2 2006/10/27 22:32:45 mrg Exp $ */

/* We unconditionally use the NetBSD RMD160 in libnbcompat. */
#include "nbtool_config.h"
#include "../../sys/sys/rmd160.h"

/* fix-batch-au: RMD160_BLOCK_LENGTH (netbsd-11 sys/sys/rmd160.h) */
#ifndef RMD160_BLOCK_LENGTH
#define	RMD160_BLOCK_LENGTH	64
#endif
