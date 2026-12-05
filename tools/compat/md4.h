/*	$NetBSD: md4.h,v 1.3 2003/10/27 00:12:43 lukem Exp $	*/

/* We unconditionally use the NetBSD MD4 in libnbcompat. */
#include "nbtool_config.h"
#include "../../sys/sys/md4.h"

/* fix-batch-au: MD4_BLOCK_LENGTH (netbsd-11 sys/sys/md4.h) */
#ifndef MD4_BLOCK_LENGTH
#define	MD4_BLOCK_LENGTH	64
#endif
