/*	$NetBSD: sha1.h,v 1.5 2013/02/07 20:30:29 christos Exp $	*/

/* We unconditionally use the NetBSD sha1 in libnbcompat. */
#include "nbtool_config.h"
#include "../../sys/sys/sha1.h"

/* fix-batch-au: SHA1_BLOCK_LENGTH (netbsd-11 sys/sys/sha1.h) */
#ifndef SHA1_BLOCK_LENGTH
#define	SHA1_BLOCK_LENGTH	64
#endif
